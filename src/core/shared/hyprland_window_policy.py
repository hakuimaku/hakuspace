# HAKU-DESC: Applies and verifies reversible floating window policy for the selected Hyprland session.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"session","interface":"hyprland_window_policy.py"}
# HAKU-TAGS: hyprland, window-mode, placement

from contextlib import contextmanager
import math
import os
from pathlib import Path
import re
import shlex
import stat
import time
import uuid

from hyprland_titlebar_style import revision

OPT_OUT = "hakuspace-keep-tiled"
MODAL = "hakuspace-floating-modal"
TOKEN_PATTERN = re.compile(r"[a-f0-9]{32}")
WINDOW_ID = re.compile(r"[a-f0-9]{1,16}")
ADDRESS = re.compile(r"0x[a-f0-9]{1,16}")
FIRST_ADDRESSES_LIMIT = 16384
BAR_HEIGHT = 30
BORDER_MARGIN = 4
EXCEPTION_CLASSES = {
    "hyprland-run", "qs", "hyprland-share-picker", "xdg-desktop-portal-gtk", "xdg-desktop-portal-gnome",
}


class Failure(Exception):
    def __init__(self, reason, detail=None):
        super().__init__(detail or reason)
        self.reason = reason


def token_valid(value):
    return isinstance(value, str) and TOKEN_PATTERN.fullmatch(value)


def integer_pair(value):
    return isinstance(value, list) and len(value) == 2 and all(type(part) is int for part in value)


def valid_policy(policy, valid_session):
    if policy is None:
        return True
    if not isinstance(policy, dict) or policy.keys() != {
            "epoch", "session", "phase", "worker", "windows", "seen", "parked", "first_addresses",
    }:
        return False
    worker = policy["worker"]
    if (not token_valid(policy["epoch"]) or not valid_session(policy["session"])
            or policy["phase"] not in ("starting", "active", "stopping")
            or worker is not None and (not integer_pair(worker) or worker[0] <= 1 or worker[1] < 0)):
        return False
    seen = policy["seen"]
    if (not isinstance(seen, list) or len(seen) > 2048
            or any(not isinstance(value, str) or not WINDOW_ID.fullmatch(value) for value in seen)):
        return False
    windows = policy["windows"]
    if not isinstance(windows, dict) or len(windows) > 2048:
        return False
    for key, item in windows.items():
        if (not WINDOW_ID.fullmatch(key) or not isinstance(item, dict)
                or item.keys() != {"address", "workspace", "stage"}
                or not isinstance(item["address"], str) or not ADDRESS.fullmatch(item["address"])
                or not isinstance(item["workspace"], str)
                or item["stage"] not in ("intent", "managed", "override", "rollback")):
            return False
    parked = policy["parked"]
    if not isinstance(parked, dict) or not parked.keys() <= windows.keys():
        return False
    for key, item in parked.items():
        if (not isinstance(item, dict) or item.keys() != {"workspace", "monitor", "at", "size", "stage"}
                or not isinstance(item["workspace"], str) or not item["workspace"]
                or not isinstance(item["monitor"], str) or not item["monitor"]
                or not integer_pair(item["at"]) or not integer_pair(item["size"]) or min(item["size"]) <= 0
                or item["stage"] not in {"parking", "parked", "restoring"}):
            return False
    first_addresses = policy["first_addresses"]
    if not isinstance(first_addresses, dict) or len(first_addresses) > FIRST_ADDRESSES_LIMIT:
        return False
    if any(not ADDRESS.fullmatch(address) or stable is not None and (
            not isinstance(stable, str) or not WINDOW_ID.fullmatch(stable)) for address, stable in first_addresses.items()):
        return False
    return True


def lua_string(value):
    return '"' + "".join(f"\\{byte:03d}" for byte in os.fsencode(value)) + '"'


def has_tag(client, tag):
    return any(value in {tag, tag + "*"} for value in client["tags"])


def eligible(client):
    return (client["mapped"] and not client["hidden"] and client["acceptsInput"]
            and not client["pinned"] and not client["pinFullscreened"]
            and client["fullscreen"] == 0 and client["fullscreenClient"] == 0
            and client["workspace"]["type"] in {"normal", "named"}
            and not client["grouped"] and client["swallowing"] == "0x0"
            and client["class"].casefold() not in EXCEPTION_CLASSES
            and all(client[name].casefold() != "picture-in-picture" for name in ("initialTitle", "title"))
            and not has_tag(client, MODAL) and not has_tag(client, OPT_OUT))


def workarea(monitor, bar_height=BAR_HEIGHT, border=BORDER_MARGIN):
    scale = monitor["scale"]
    if not isinstance(scale, (int, float)) or not math.isfinite(scale) or scale <= 0:
        raise Failure("invalid_workarea")
    width, height = monitor["width"], monitor["height"]
    if monitor["transform"] in {1, 3, 5, 7}:
        width, height = height, width
    left, top, right, bottom = monitor["reserved"]
    x = monitor["x"] + left + border
    y = monitor["y"] + top + bar_height + border
    width = math.floor(width / scale) - left - right - 2 * border
    height = math.floor(height / scale) - top - bottom - bar_height - 2 * border
    if min(width, height) <= 0:
        raise Failure("invalid_workarea")
    return x, y, width, height


def preferred_size(work, client, minimum, maximum):
    size = []
    for requested, available, low, high in zip(client["size"], work, minimum, maximum):
        preference = min(requested, int(available * 0.82), available)
        size.append(max(1, math.ceil(low), min(preference, math.floor(high) if high is not None else available)))
    return size


def session_clients(session):
    reply = session.json_ipc("clients")
    if not isinstance(reply, list) or len(reply) > 2048:
        raise Failure("invalid_window_snapshot")
    clients = {}
    for client in reply:
        stable = client.get("stableId") if isinstance(client, dict) else None
        if (not isinstance(stable, str) or not WINDOW_ID.fullmatch(stable) or stable in clients
                or not isinstance(client.get("address"), str) or not ADDRESS.fullmatch(client["address"])):
            raise Failure("invalid_window_snapshot")
        clients[stable] = client
    return clients


class WindowPolicy:
    def __init__(self, store, session, state):
        self.store = store
        self.session = session
        self.state = state
        self.data = state["policy"]
        self.directory = (Path(self.data["session"]["runtime"]) / "hakuspace" / "hyprland-titlebars"
                          / self.data["epoch"])
        self.token = self.directory / "permit"
        self.style_path = self.directory / "titlebar-style.json"
        self.tag = "hakuspace-floating-" + self.data["epoch"]
        self.holding = "special:hakuspace-minimized-" + self.data["epoch"]

    def save(self):
        self.store.write(self.state)

    def check_directory(self):
        try:
            info = self.directory.lstat()
        except FileNotFoundError:
            return False
        if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
            raise Failure("unsafe_policy_directory")
        return True

    def revoke(self):
        if self.check_directory():
            self.token.unlink(missing_ok=True)

    def clear_files(self):
        if not self.check_directory():
            return
        self.revoke()
        for name in ("worker.log", "worker-ready", self.style_path.name):
            (self.directory / name).unlink(missing_ok=True)
        for file in self.directory.glob("override-*"):
            if WINDOW_ID.fullmatch(file.name.removeprefix("override-")):
                file.unlink()
        self.directory.rmdir()

    @contextmanager
    def permit(self):
        # The transition lock excludes live writers. Revoke a permit left by an interrupted writer.
        self.revoke()
        nonce = uuid.uuid4().hex
        descriptor = os.open(self.token, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        try:
            with os.fdopen(descriptor, "w") as stream:
                stream.write(nonce)
            yield (
                f"local f=io.open({lua_string(self.token)}, 'r'); if not f then return 'revoked' end; "
                f"local n=f:read('*a'); f:close(); if n~='{nonce}' then return 'revoked' end; "
            )
        finally:
            self.revoke()

    def mutate(self, script, allow_skip=False, extra_success=()):
        with self.permit() as guard:
            result = self.session.ipc("repl", guard + script)
        if result == "done" or allow_skip and result == "skip" or result in extra_success:
            return result
        raise Failure("window_mutation_unverified", result[:280])

    def arm(self, style, barrier=None):
        self.check_directory()
        self.revoke()
        style_revision = revision(style)

        def color(key):
            value = style[key][1:]
            return f"{'rgb' if len(value) == 6 else 'rgba'}({value})"

        tracking = ",".join(
            f"['{stable}']=true" for stable, record in self.data["windows"].items() if record["stage"] != "override"
        )
        event = f"hl.dispatch(hl.dsp.event('{barrier}'))" if barrier else ""
        minimize = shlex.join([
            str(Path(__file__).with_name("hyprland_mode_ctl.sh").resolve()),
            "_minimize-button", self.data["epoch"], "%WINDOW%",
        ])
        # Record manual unfloat synchronously, before the worker can process its queued event.
        self.mutate(f"""
local old=_G.hakuspace_window_policy
if old and old.epoch~='{self.data['epoch']}' then return 'foreign scope' end
if old and old.style~='{style_revision}' then return 'reload required before changing button records' end
if not old then
    local current={{epoch='{self.data['epoch']}', tracked={{{tracking}}}, overrides={{}}}}
    current.modal=hl.window_rule({{name='{self.tag}-modal',match={{modal=true}},tag='+{MODAL}'}})
    current.observer=hl.on('window.update_state', function(w,s)
        local id=w.stable_id
        if id and s.float==false and current.tracked[id] and id~=current.applying then
            current.overrides[id]=true
            local file=io.open({lua_string(self.directory)} .. '/override-' .. id,'w')
            if file then file:close() end
        end
    end)
    _G.hakuspace_window_policy=current
    local btn=hl.plugin and hl.plugin.hyprbars and hl.plugin.hyprbars.add_button
    if not btn then return 'missing titlebar interface' end
    local prefix='hyprctl -i {self.session.signature} dispatch '
    local maximize= [[']] .. [[hl.dsp.window.fullscreen({{window="address:%WINDOW%", mode="maximized",action="toggle"}})]] .. [[']]
    local close= [[']] .. [[hl.dsp.window.close({{window="address:%WINDOW%"}})]] .. [[']]
    btn({{bg_color='{color("button")}',fg_color='{color("button_glyph")}',size={style["button_size"]},icon='×',shape='close',action=prefix..close}})
    btn({{bg_color='{color("button")}',fg_color='{color("button_glyph")}',size={style["button_size"]},icon='□',shape='maximize',action=prefix..maximize}})
    btn({{bg_color='{color("button")}',fg_color='{color("button_glyph")}',size={style["button_size"]},icon='−',shape='minimize',action={lua_string(minimize)}}})
    local scoped={{tag='{self.tag}'}}
    current.frame=hl.window_rule({{name='{self.tag}-frame',match=scoped,rounding={style["radius"]},border_size={style["border"]}}})
    current.csd=hl.window_rule({{name='{self.tag}-csd',match={{tag='{self.tag}',xwayland=false}},["hyprbars:no_bar"]='csd'}})
    current.active=hl.window_rule({{name='{self.tag}-active',match={{tag='{self.tag}',focus=true}},border_color='{color("frame_active")}',["hyprbars:title_color"]='{color("title_active")}'}})
    current.inactive=hl.window_rule({{name='{self.tag}-inactive',match={{tag='{self.tag}',focus=false}},border_color='{color("frame_inactive")}',["hyprbars:title_color"]='{color("title_inactive")}'}})
    hl.config({{plugin={{hyprbars={{on_double_click=prefix..maximize}}}}}})
    current.style='{style_revision}'
end
hl.config({{plugin={{hyprbars={{
    enabled=true,workspace_tag='{self.tag}',bar_height={style["height"]},
    bar_color='{color("active")}',bar_color_inactive='{color("inactive")}',
    col={{text='{color("title_active")}' }},
    bar_app_icon=true,bar_title_enabled=true,bar_text_align='left',
    bar_text_font={lua_string(style["font"])},bar_text_size={style["font_size"]},
    bar_padding={style["padding"]},bar_button_padding={style["button_gap"]},
    button_rounding={style["button_radius"]},button_border_size={style["button_outline"]},
    button_border_color='{color("button_border")}',inactive_button_color='{color("button_inactive")}',
    icon_on_hover=false,
}}}}}})
hl.exec_scheduled_prop_refresh_immediately()
{event}
return 'done'
""")
        self.session.verify_config()
        self.verify_scope(style)

    def applied_style(self):
        return self.session.ipc(
            "repl", f"local s=_G.hakuspace_window_policy; if s and s.epoch=='{self.data['epoch']}' then return s.style end",
        )

    def scope_live(self):
        return self.session.ipc(
            "repl", f"local s=_G.hakuspace_window_policy; return s and s.epoch=='{self.data['epoch']}' and s.observer:is_active() and s.modal:is_enabled()",
        ) == "true"

    def verify_scope(self, style=None):
        if not self.scope_live():
            raise Failure("window_scope_unverified")
        enabled = self.session.json_ipc("getoption", "plugin:hyprbars:enabled")
        tag = self.session.json_ipc("getoption", "plugin:hyprbars:workspace_tag")
        if enabled.get("bool") is not True or tag.get("str") != self.tag:
            raise Failure("titlebar_scope_unverified")
        if style is not None:
            height = self.session.json_ipc("getoption", "plugin:hyprbars:bar_height")
            if self.applied_style() != revision(style) or height.get("int") != style["height"]:
                raise Failure("titlebar_style_pending")

    def heartbeat(self):
        try:
            stamp = (self.directory / "worker-ready").stat().st_mtime
        except FileNotFoundError:
            return False
        return 0 <= time.time() - stamp <= 4

    def parking_hidden(self):
        return all(monitor["specialWorkspace"]["address"] != self.holding for monitor in self.session.json_ipc("monitors"))

    def verify_windows(self):
        seen = set(self.data["seen"])
        parked = self.data.get("parked", {})
        clients = self.clients()
        if parked and (not parked.keys() <= clients.keys() or not self.parking_hidden()):
            raise Failure("minimize_pending")
        for stable, client in clients.items():
            record = self.data["windows"].get(stable)
            parking = parked.get(stable)
            if record and record["stage"] not in {"managed", "override"}:
                raise Failure("window_policy_pending")
            in_holding = client["workspace"].get("address") == self.holding
            if in_holding != bool(parking) or parking and parking["stage"] != "parked":
                raise Failure("minimize_pending")
            if (record and record["stage"] == "managed" and (not client["floating"] or not has_tag(client, self.tag))
                    or stable not in seen and not client["floating"] and eligible(client)):
                raise Failure("window_policy_pending")

    def disarm(self, has_plugin):
        plugin = "hl.config({plugin={hyprbars={enabled=false}}});" if has_plugin else ""
        self.mutate(f"""
local scope=_G.hakuspace_window_policy
if scope and scope.epoch~='{self.data['epoch']}' then return 'foreign scope' end
if scope then
    scope.observer:remove()
    for _,rule in pairs({{scope.modal,scope.frame,scope.csd,scope.active,scope.inactive}}) do rule:set_enabled(false) end
    _G.hakuspace_window_policy=nil
end
{plugin}
hl.exec_scheduled_prop_refresh_immediately()
return 'done'
""")

    def clients(self):
        return session_clients(self.session)

    def window_guard(self, stable, record, require_scope=True):
        scope_check = (
            f"if not scope or scope.epoch~='{self.data['epoch']}' then return 'missing scope' end"
            if require_scope else f"if scope and scope.epoch~='{self.data['epoch']}' then return 'foreign scope' end"
        )
        return f"""
local scope=_G.hakuspace_window_policy
{scope_check}
local selected='stableid:{stable}'
local w=hl.get_window(selected)
if not w or not w.mapped then return 'skip' end
if w.address~='{record['address']}' then return 'identity changed' end
local function tag(value)
    for _,name in ipairs(w.tags) do if name==value or name==value..'*' then return true end end
    return false
end
local function act(name, args)
    args.window=selected
    return hl.dispatch(hl.dsp.window[name](args))
end
local function unsafe()
    return w.hidden or not w.workspace or w.workspace.special
        or w.pinned or w.pin_fullscreened or w.fullscreen~=0 or w.fullscreen_client~=0 or w.group or w.swallowing
        or tag('{OPT_OUT}') or tag('{MODAL}')
end
"""

    def admit(self, style):
        clients = self.clients()
        seen = set(self.data["seen"]) & clients.keys()
        for stable in self.data["windows"].keys() - clients.keys():
            self.data["parked"].pop(stable, None)
            del self.data["windows"][stable]
        to_convert = [client for stable, client in clients.items() if stable not in seen
                      and not client["floating"] and eligible(client)]
        self.data["seen"] = sorted(clients.keys() - {client["stableId"] for client in to_convert})
        self.save()
        if not to_convert:
            return
        monitors = {monitor["id"]: monitor for monitor in self.session.json_ipc("monitors")}
        for client in to_convert:
            stable = client["stableId"]
            monitor = monitors.get(client["monitor"])
            if monitor is None:
                raise Failure("monitor_unavailable")
            minimum = self.session.json_ipc("getprop", f"stableid:{stable}", "min_size")["min_size"]
            maximum = self.session.json_ipc("getprop", f"stableid:{stable}", "max_size")["max_size"]
            x, y, area_width, area_height = workarea(monitor, style["height"], style["border"])
            width, height = preferred_size((area_width, area_height), client, minimum, maximum)
            record = {"address": client["address"], "workspace": client["workspace"]["address"], "stage": "intent"}
            self.data["windows"][stable] = record
            address = record["address"]
            first = self.data["first_addresses"]
            if address in first:
                if first[address] != stable:
                    first[address] = None
            elif len(first) < FIRST_ADDRESSES_LIMIT:
                first[address] = stable
            self.data["seen"].append(stable)
            self.save()
            result = self.mutate(self.window_guard(stable, record) + f"""
if unsafe() or w.floating or not w.accepts_input or w.workspace.addressable_name~={lua_string(record['workspace'])} then return 'skip' end
if tag('{self.tag}') then return 'foreign window tag' end
scope.tracked['{stable}']=true
act('tag',{{tag='+{self.tag}'}})
act('float',{{action='enable'}})
if not w.floating then return 'float failed' end
act('resize',{{x={width},y={height}}})
local size=w.size
local x={x}+math.max(0, math.floor(({area_width}-size.x)/2))
local y={y}+math.max(0, math.floor(({area_height}-size.y)/2))
act('move',{{x=x,y=y}})
if math.abs(w.at.x-x)>2 or math.abs(w.at.y-y)>2 or not tag('{self.tag}')
    or w.workspace.addressable_name~={lua_string(record['workspace'])}
    or (size.x<={area_width} and w.at.x+w.size.x>{x + area_width + 2})
    or (size.y<={area_height} and w.at.y+w.size.y>{y + area_height + 2}) then return 'placement unverified' end
return 'done'
""", allow_skip=True)
            if result == "skip":
                self.data["windows"].pop(stable)
            else:
                record["stage"] = "managed"
            self.save()

    def observe_events(self, events, stream, style, previous_style):
        reload_seen = any(name == "configreloaded" for name, _ in events)
        if style != previous_style and not reload_seen and self.applied_style() != revision(style):
            self.session.verify_config()
            answer = self.session.ipc("reload", "config-only")
            if answer != "ok":
                raise Failure("titlebar_style_reload_failed", answer[:280])
            events.extend(stream.until_event(("configreloaded", ""), self.session.deadline))
            reload_seen = True
        if reload_seen:
            self.session.verify_config()
            barrier = "hakuspace-policy-ready-" + uuid.uuid4().hex
            self.arm(style, barrier)
            # Drain float changes from the interval when reload had removed the observer.
            events.extend(stream.until(barrier, self.session.deadline))
        overrides = {"0x" + value.partition(",")[0] for name, value in events
                     if name == "changefloatingmode" and value.endswith(",0")}
        for stable, record in self.data["windows"].items():
            if record["address"] in overrides and record["stage"] == "managed":
                record["stage"] = "override"
                self.save()
                self.remove_tag(stable, record)
        previous_inset = previous_style["height"] + previous_style["border"]
        inset = style["height"] + style["border"]
        if inset > previous_inset:
            self.keep_titlebars_reachable(previous_inset, inset)
        if reload_seen or events:
            self.admit(style)

    def keep_titlebars_reachable(self, previous_inset, inset):
        monitors = {monitor["id"]: monitor for monitor in self.session.json_ipc("monitors")}
        for stable, client in self.clients().items():
            record = self.data["windows"].get(stable)
            if not record or record["stage"] != "managed" or not client["floating"] or not eligible(client):
                continue
            monitor = monitors.get(client["monitor"])
            if monitor is None:
                raise Failure("monitor_unavailable")
            edge = monitor["y"] + monitor["reserved"][1]
            x, y = client["at"]
            if not edge + previous_inset <= y < edge + inset:
                continue
            self.mutate(self.window_guard(stable, record) + f"""
if unsafe() or scope.overrides['{stable}'] or not w.floating or not tag('{self.tag}')
    or not w.monitor or w.monitor.id~={client["monitor"]} or w.at.y~={y} or w.at.x~={x} then return 'skip' end
local edge=w.monitor.y+w.monitor.reserved.top
local top=math.ceil(edge+{inset})
if w.at.y<edge+{previous_inset} or w.at.y>=top then return 'skip' end
act('move',{{x={x},y=top}})
if w.at.y<top-2 then return 'titlebar remains outside workarea' end
return 'done'
""", allow_skip=True)

    def remove_tag(self, stable, record, require_scope=True):
        self.mutate(self.window_guard(stable, record, require_scope=require_scope) + f"""
if tag('{self.tag}') then act('tag',{{tag='-{self.tag}'}}) end
if scope then scope.tracked['{stable}']=nil end
if tag('{self.tag}') then return 'tag removal failed' end
return 'done'
""", allow_skip=True)


    def rollback(self):
        self.revoke()
        clients = self.clients()
        trusted_scope = self.scope_live()
        first_error = None
        for stable, record in list(self.data["windows"].items()):
            client = clients.get(stable)
            if not client:
                del self.data["windows"][stable]
                self.save()
                continue
            if record["stage"] == "intent" and not has_tag(client, self.tag):
                if not client["floating"]:
                    del self.data["windows"][stable]
                    self.save()
                    continue
                first_error = first_error or Failure("window_intent_unverified")
                continue
            override = record["stage"] == "override" or (self.directory / f"override-{stable}").exists()
            if not trusted_scope:
                if client["floating"] and not override:
                    first_error = first_error or Failure(
                        "window_ownership_ambiguous",
                        f"Window {stable} may have been changed while observation was unavailable. Tile or close it before recover.",
                    )
                    continue
                try:
                    self.remove_tag(stable, record, require_scope=False)
                except (Failure, OSError) as exc:
                    first_error = first_error or exc
                    continue
                del self.data["windows"][stable]
                self.save()
                continue
            if not override:
                record["stage"] = "rollback"
                self.save()
            try:
                self.mutate(self.window_guard(stable, record) + f"""
local override={str(override).lower()} or scope.overrides['{stable}']
if not override and w.floating then
    if not tag('{self.tag}') or unsafe() then return 'unsafe rollback' end
    scope.applying='{stable}'
    act('float',{{action='disable'}})
    scope.applying=nil
    if w.floating then return 'retile failed' end
end
if tag('{self.tag}') then act('tag',{{tag='-{self.tag}'}}) end
scope.tracked['{stable}']=nil
if tag('{self.tag}') then return 'tag removal failed' end
return 'done'
""", allow_skip=True)
            except (Failure, OSError) as exc:
                first_error = first_error or exc
                continue
            del self.data["windows"][stable]
            self.save()
        if first_error:
            raise first_error
