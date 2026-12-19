# HAKU-DESC: Applies and verifies reversible floating window policy for the selected Hyprland session.
# HAKU-META: {"v":1,"scope":"shared","kind":"controller","domain":"session","interface":"hyprland_window_policy.py"}
# HAKU-TAGS: hyprland, window-mode, placement

from contextlib import contextmanager
import json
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
MAXIMIZED = "hakuspace-maximized"
TOKEN_PATTERN = re.compile(r"[a-f0-9]{32}")
WINDOW_ID = re.compile(r"[a-f0-9]{1,16}")
ADDRESS = re.compile(r"0x[a-f0-9]{1,16}")
FIRST_ADDRESSES_LIMIT = 16384
GEOMETRY_LIMIT = 128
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


def clamped_size(work, requested, minimum, maximum):
    size = []
    for req, available, low, high in zip(requested, work, minimum, maximum):
        ceiling = math.floor(high) if high is not None else available
        size.append(max(1, math.ceil(low), min(req, available, ceiling)))
    return size


def valid_geometry_entry(item):
    return (isinstance(item, dict)
            and item.keys() == {"at", "size", "maximized", "monitor", "updated"}
            and integer_pair(item["at"]) and integer_pair(item["size"]) and min(item["size"]) > 0
            and isinstance(item["maximized"], bool)
            and isinstance(item["monitor"], str)
            and type(item["updated"]) is int)


def geometry_eligible(client):
    return (client["mapped"] and not client["hidden"] and client["acceptsInput"]
            and not client["pinned"] and not client["pinFullscreened"]
            and client["fullscreen"] in (0, 1) and client["fullscreenClient"] == 0
            and client["workspace"]["type"] in {"normal", "named"}
            and not client["grouped"] and client["swallowing"] == "0x0"
            and client["class"].casefold() not in EXCEPTION_CLASSES
            and all(client[name].casefold() != "picture-in-picture" for name in ("initialTitle", "title"))
            and not has_tag(client, MODAL) and not has_tag(client, OPT_OUT))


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
        self.visibility_path = self.directory / "bars-hidden"
        self.style_path = self.directory / "titlebar-style.json"
        store_dir = getattr(store, "directory", None)
        self.geometry_path = (store_dir / "window-geometry.json") if isinstance(store_dir, Path) else None
        self.tag = "hakuspace-floating-" + self.data["epoch"]
        self.holding = "special:hakuspace-minimized-" + self.data["epoch"]

    def load_geometry(self):
        if self.geometry_path is None:
            return {}
        try:
            info = self.geometry_path.lstat()
        except FileNotFoundError:
            return {}
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_size > 262144:
            return {}
        try:
            data = json.loads(self.geometry_path.read_text())
        except (OSError, ValueError):
            return {}
        if not isinstance(data, dict) or data.get("schema") != 1 or not isinstance(data.get("classes"), dict):
            return {}
        valid = {k: v for k, v in data["classes"].items() if isinstance(k, str) and k and valid_geometry_entry(v)}
        if len(valid) > GEOMETRY_LIMIT:
            top = sorted(valid.items(), key=lambda pair: pair[1]["updated"], reverse=True)[:GEOMETRY_LIMIT]
            valid = dict(top)
        return valid

    def save_geometry(self, classes):
        if self.geometry_path is None:
            return
        if len(classes) > GEOMETRY_LIMIT:
            classes = dict(sorted(classes.items(), key=lambda pair: pair[1]["updated"], reverse=True)[:GEOMETRY_LIMIT])
        self.geometry_path.parent.mkdir(parents=True, exist_ok=True)
        temp = self.geometry_path.with_name(f".{self.geometry_path.name}.{uuid.uuid4().hex}")
        descriptor = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        try:
            with os.fdopen(descriptor, "w") as stream:
                json.dump({"schema": 1, "classes": classes}, stream, sort_keys=True)
            os.replace(temp, self.geometry_path)
        except Exception:
            temp.unlink(missing_ok=True)
            raise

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
        for name in ("worker.log", "worker-ready", self.style_path.name, self.visibility_path.name):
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
        ctl_cmd = shlex.quote(str(Path(__file__).with_name("hyprland_mode_ctl.sh").resolve()))
        # Record manual unfloat synchronously, before the worker can process its queued event.
        self.mutate(f"""
local old=_G.hakuspace_window_policy
if old and old.epoch~='{self.data['epoch']}' then return 'foreign scope' end
if old and old.style~='{style_revision}' then return 'reload required before changing button records' end
if not old then
    local current={{epoch='{self.data['epoch']}', tracked={{{tracking}}}, overrides={{}}, snapped={{}}, closed_geom={{}}, drag_active=true, ignore_drag_ticks=0, drag={{id=nil, x=0, y=0, w=0, h=0, cx=0, cy=0, moving=false, still=0, pre=nil, was_snapped=false, suppressed=false}}}}
    local visibility_path={lua_string(self.visibility_path)}
    current.extra={{}}
    local saved=io.open(visibility_path,'r')
    current.bars_hidden=saved~=nil and saved:read('*l')=='1'
    if saved then
        for line in saved:lines() do
            local id,gain=line:match('^([0-9a-f]+) (%d+)$')
            if current.tracked[id] then current.extra[id]=tonumber(gain) end
        end
        saved:close()
    end
    local function save_visibility()
        local file=io.open(visibility_path,'w')
        if not file then return end
        file:write(current.bars_hidden and '1\\n' or '0\\n')
        for id,gain in pairs(current.extra) do
            file:write(id,' ',tostring(math.floor(gain)),'\\n')
        end
        file:close()
    end
    local function remember_gain(id,gain)
        if current.extra[id]==gain then return end
        current.extra[id]=gain
        if not current.syncing then save_visibility() end
    end
    current.modal=hl.window_rule({{name='{self.tag}-modal',match={{modal=true}},tag='+{MODAL}'}})
    current.observer=hl.on('window.update_state', function(w,s)
        local id=w.stable_id
        if id and s.float==false and current.tracked[id] and id~=current.applying then
            remember_gain(id,nil)
            current.overrides[id]=true
            current.snapped[id]=nil
            local file=io.open({lua_string(self.directory)} .. '/override-' .. id,'w')
            if file then file:close() end
        end
    end)
    current.raise_observer=hl.on('window.active', function(w)
        if w and w.mapped and w.floating and not w.hidden and not w.pinned and w.stable_id then
            hl.dispatch(hl.dsp.window.alter_zorder({{mode='top',window='stableid:'..w.stable_id}}))
        end
    end)
    current.close_observer=hl.on('window.close', function(w)
        local id=w and w.stable_id
        if not id or not current.tracked[id] then return end
        local extra=current.extra[id] or 0
        remember_gain(id,nil)
        if not w.floating or w.fullscreen==2 then return end
        local cls=w.class
        if not cls or cls=='' then return end
        cls=cls:gsub('[\\t\\r\\n]', '')
        local prev=current.snapped[id]
        current.snapped[id]=nil
        local ax=prev and prev.x or math.floor(w.at.x)
        local ay=prev and prev.y or math.floor(w.at.y)
        local aw=prev and prev.w or math.floor(w.size.x)
        local ah=prev and prev.h or math.floor(w.size.y)
        if not prev then ay=ay+extra; ah=ah-extra end
        if aw<=0 or ah<=0 then return end
        local mon=(w.monitor and w.monitor.name or ''):gsub('[\\t\\r\\n]', '')
        local is_max=(w.fullscreen==1)
        if not is_max then
            for _,name in ipairs(w.tags) do
                if name=='{MAXIMIZED}' or name=='{MAXIMIZED}*' then is_max=true; break end
            end
        end
        local maxd=is_max and '1' or '0'
        current.closed_geom[#current.closed_geom+1]=table.concat({{cls,ax,ay,aw,ah,maxd,mon}}, '\\t')
    end)
    _G.hakuspace_window_policy=current
    local btn=hl.plugin and hl.plugin.hyprbars and hl.plugin.hyprbars.add_button
    if not btn then return 'missing titlebar interface' end
    local prefix='hyprctl -i {self.session.signature} dispatch '
    local maximize= 'hyprctl -i {self.session.signature} repl "local s=_G.hakuspace_window_policy; if s and s.toggle_maximize then s.toggle_maximize(\\'address:%WINDOW%\\') end"'
    local minimize= 'hyprctl -i {self.session.signature} repl "local s=_G.hakuspace_window_policy; if s and s.minimize_window then s.minimize_window(\\'address:%WINDOW%\\') end"'
    local close= [[']] .. [[hl.dsp.window.close({{window="address:%WINDOW%"}})]] .. [[']]
    btn({{bg_color='{color("button_close")}',fg_color='{color("button_glyph")}',size={style["button_size"]},icon='',shape='',action=prefix..close}})
    btn({{bg_color='{color("button_maximize")}',fg_color='{color("button_glyph")}',size={style["button_size"]},icon='',shape='',action=maximize}})
    btn({{bg_color='{color("button_minimize")}',fg_color='{color("button_glyph")}',size={style["button_size"]},icon='',shape='',action=minimize}})
    local scoped={{tag='{self.tag}'}}
    current.frame=hl.window_rule({{name='{self.tag}-frame',match=scoped,border_size={style["border"]}}})
    current.active=hl.window_rule({{name='{self.tag}-active',match={{tag='{self.tag}',focus=true}},border_color='{color("frame_active")}',["hyprbars:title_color"]='{color("title_active")}'}})
    current.inactive=hl.window_rule({{name='{self.tag}-inactive',match={{tag='{self.tag}',focus=false}},border_color='{color("frame_inactive")}',["hyprbars:title_color"]='{color("title_inactive")}'}})
    hl.config({{plugin={{hyprbars={{on_double_click=maximize}}}}}})
    local function has_snap_tag(w, value)
        for _,name in ipairs(w.tags) do if name==value or name==value..'*' then return true end end
        return false
    end
    local function workarea_of(m)
        if not m then return nil end
        local scale=(m.scale and m.scale>0) and m.scale or 1
        local mw,mh=m.width,m.height
        local tr=m.transform
        if tr==1 or tr==3 or tr==5 or tr==7 then mw,mh=mh,mw end
        local res=m.reserved
        local border={style["border"]}
        local bar=current.bars_hidden and 0 or {style["height"]}
        local ax=math.floor(m.x+res.left+border)
        local ay=math.floor(m.y+res.top+bar+border)
        local aw=math.floor(mw/scale)-math.floor(res.left)-math.floor(res.right)-2*border
        local ah=math.floor(mh/scale)-math.floor(res.top)-math.floor(res.bottom)-bar-2*border
        if aw<=0 or ah<=0 then return nil end
        return ax,ay,aw,ah
    end
    -- Snap and disk records use content coordinates with the titlebar visible.
    local function normal_rect(id,x,y,width,height)
        local extra=current.extra[id] or 0
        return {{x=x,y=y+extra,w=width,h=math.max(1,height-extra)}}
    end
    local function set_maximize(w, mode, target_monitor)
        local id=w and w.stable_id
        local m=target_monitor or (w and w.monitor)
        if not w or not w.mapped or not id or not w.floating or not has_snap_tag(w,'{self.tag}')
            or w.hidden or not w.workspace or w.workspace.special
            or w.pinned or w.pin_fullscreened or w.group or w.swallowing
            or has_snap_tag(w,'{OPT_OUT}') or has_snap_tag(w,'{MODAL}') or not m then
            if w and w.address then
                hl.dispatch(hl.dsp.window.fullscreen({{window='address:'..w.address,mode='maximized',action=mode}}))
            else
                hl.dispatch(hl.dsp.window.fullscreen({{mode='maximized',action=mode}}))
            end
            return
        end
        if w.fullscreen==2 then return end
        local sel='stableid:'..id
        local is_max=has_snap_tag(w,'{MAXIMIZED}') or w.fullscreen==1
        local want_max=(mode=='set') or (mode=='toggle' and not is_max)
        if want_max then
            if w.fullscreen==1 then
                hl.dispatch(hl.dsp.window.fullscreen({{window=sel,mode='maximized',action='unset'}}))
            end
            if not current.snapped[id] then
                current.snapped[id]=normal_rect(id,w.at.x,w.at.y,w.size.x,w.size.y)
            end
            local ax,ay,aw,ah=workarea_of(m)
            if not ax then return end
            hl.dispatch(hl.dsp.window.tag({{window=sel,tag='+{MAXIMIZED}'}}))
            remember_gain(id,current.bars_hidden and {style["height"]} or nil)
            hl.dispatch(hl.dsp.window.resize({{window=sel,x=aw,y=ah}}))
            hl.dispatch(hl.dsp.window.move({{window=sel,x=ax,y=ay}}))
            hl.dispatch(hl.dsp.window.alter_zorder({{mode='top',window=sel}}))
            current.ignore_drag_ticks=3
        else
            if w.fullscreen==1 then
                hl.dispatch(hl.dsp.window.fullscreen({{window=sel,mode='maximized',action='unset'}}))
            end
            if has_snap_tag(w,'{MAXIMIZED}') then
                hl.dispatch(hl.dsp.window.tag({{window=sel,tag='-{MAXIMIZED}'}}))
            end
            local prev=current.snapped[id]
            if prev then
                current.snapped[id]=nil
                hl.dispatch(hl.dsp.window.resize({{window=sel,x=prev.w,y=prev.h}}))
                hl.dispatch(hl.dsp.window.move({{window=sel,x=prev.x,y=prev.y}}))
                current.extra[id]=nil
                current.sync_bar(w)
            end
            current.ignore_drag_ticks=3
        end
    end
    current.toggle_maximize=function(selector)
        local w=selector and hl.get_window(selector) or hl.get_active_window()
        set_maximize(w, 'toggle')
    end
    local ctl_bin={lua_string(ctl_cmd)}
    current.minimize_window=function(selector)
        local w=selector and hl.get_window(selector) or hl.get_active_window()
        if w and w.mapped and w.stable_id and w.stable_id:match('^[0-9a-f]+$') then
            hl.exec_cmd(ctl_bin .. ' minimize {self.data["epoch"]} ' .. w.stable_id)
        end
    end
    local function snap_to_side(w, dir, target_monitor)
        local id=w and w.stable_id
        local m=target_monitor or (w and w.monitor)
        if not id or not m then return end
        local sel='stableid:'..id
        if not current.snapped[id] then
            current.snapped[id]=normal_rect(id,w.at.x,w.at.y,w.size.x,w.size.y)
        end
        if w.fullscreen==1 then
            hl.dispatch(hl.dsp.window.fullscreen({{window=sel,mode='maximized',action='unset'}}))
        end
        if has_snap_tag(w,'{MAXIMIZED}') then
            hl.dispatch(hl.dsp.window.tag({{window=sel,tag='-{MAXIMIZED}'}}))
        end
        local ax,ay,aw,ah=workarea_of(m)
        if not ax then return end
        local half=math.floor(aw/2)
        local tw=(dir=='left') and half or (aw-half)
        remember_gain(id,current.bars_hidden and {style["height"]} or nil)
        hl.dispatch(hl.dsp.window.resize({{window=sel,x=tw,y=ah}}))
        local actual_w=w.size.x
        local tx=(dir=='left') and ax or math.max(ax,ax+aw-actual_w)
        hl.dispatch(hl.dsp.window.move({{window=sel,x=tx,y=ay}}))
        current.ignore_drag_ticks=3
    end
    local function snap_window(dir)
        local w=hl.get_active_window()
        local id=w and w.stable_id
        if not w or not w.mapped or not id or not w.floating or not has_snap_tag(w,'{self.tag}')
            or w.hidden or not w.workspace or w.workspace.special
            or w.pinned or w.pin_fullscreened or w.group or w.swallowing
            or has_snap_tag(w,'{OPT_OUT}') or has_snap_tag(w,'{MODAL}') or not w.monitor then
            hl.dispatch(hl.dsp.focus({{direction=dir}}))
            return
        end
        if dir~='down' and w.fullscreen==2 then
            hl.dispatch(hl.dsp.focus({{direction=dir}}))
            return
        end
        local is_max=has_snap_tag(w,'{MAXIMIZED}') or w.fullscreen==1
        if dir=='down' and not is_max and not current.snapped[id] then
            hl.dispatch(hl.dsp.focus({{direction=dir}}))
            return
        end
        if dir=='down' then
            set_maximize(w, 'unset')
            return
        end
        if dir=='up' then
            set_maximize(w, 'set')
            return
        end
        snap_to_side(w, dir, w.monitor)
    end
    local function drag_eligible(w)
        return w and w.mapped and w.stable_id and w.floating and has_snap_tag(w,'{self.tag}')
            and not w.hidden and w.workspace and not w.workspace.special
            and not w.pinned and not w.pin_fullscreened and w.fullscreen==0
            and not w.group and not w.swallowing
            and not has_snap_tag(w,'{OPT_OUT}') and not has_snap_tag(w,'{MODAL}') and w.monitor
    end
    local function end_drag_suppression()
        if current.drag.suppressed then
            current.drag.suppressed=false
            hl.dispatch(hl.dsp.event('hakuspace-drag-end'))
        end
    end
    local function reset_drag(clear_id)
        end_drag_suppression()
        current.drag.moving=false
        current.drag.still=0
        current.drag.pre=nil
        current.drag.was_snapped=false
        if clear_id then current.drag.id=nil end
    end
    current.sync_bar=function(w)
        if not drag_eligible(w) or w.fullscreen_client~=0 then return end
        local id=w.stable_id
        if not current.tracked[id] or current.overrides[id] then return end
        local extra=current.extra[id] or 0
        local target=current.bars_hidden and {style["height"]} or 0
        local expanded=current.extra[id]~=nil
        if current.bars_hidden==expanded then return end
        local sel='stableid:'..id
        local x,y,width,height=w.at.x,w.at.y,w.size.x,w.size.y
        hl.dispatch(hl.dsp.window.resize({{window=sel,x=width,y=math.max(1,height+target-extra)}}))
        -- Client size limits can reduce the actual gain. Keep the bottom edge fixed.
        local gain=w.size.y-height
        if gain~=0 then
            hl.dispatch(hl.dsp.window.move({{window=sel,x=x,y=y-gain}}))
        end
        remember_gain(id,current.bars_hidden and math.max(0,extra+gain) or nil)
    end
    current.sync_bars=function()
        current.syncing=true
        for _,w in ipairs(hl.get_windows()) do current.sync_bar(w) end
        current.syncing=false
        save_visibility()
    end
    current.toggle_bars=function()
        if _G.hakuspace_window_policy~=current then return end
        local hidden=not current.bars_hidden
        current.bars_hidden=hidden
        hl.config({{plugin={{hyprbars={{enabled=not hidden}}}}}})
        hl.exec_scheduled_prop_refresh_immediately()
        reset_drag(true)
        current.ignore_drag_ticks=3
        current.sync_bars()
    end
    local function drag_step()
        local drag=current.drag
        local w=hl.get_active_window()
        local c=hl.get_cursor_pos()
        if not drag_eligible(w) or not c then
            reset_drag(true)
            return
        end
        if drag.id~=w.stable_id or current.ignore_drag_ticks>0 then
            if current.ignore_drag_ticks>0 then
                current.ignore_drag_ticks=current.ignore_drag_ticks-1
            end
            if drag.id~=w.stable_id then
                reset_drag(false)
            end
            drag.id=w.stable_id
            drag.x=w.at.x; drag.y=w.at.y
            drag.w=w.size.x; drag.h=w.size.y
            drag.cx=c.x; drag.cy=c.y
            drag.moving=false; drag.still=0; drag.pre=nil; drag.was_snapped=false
            return
        end
        local dx=math.abs(w.at.x-drag.x)
        local dy=math.abs(w.at.y-drag.y)
        local dw=math.abs(w.size.x-drag.w)
        local dh=math.abs(w.size.y-drag.h)
        local dcx=math.abs(c.x-drag.cx)
        local dcy=math.abs(c.y-drag.cy)
        if dx+dy>=3 and dw+dh<=1 then
            if not drag.moving then
                drag.moving=true
                drag.still=0
                drag.was_snapped=(current.snapped[w.stable_id]~=nil) or has_snap_tag(w,'{MAXIMIZED}')
                drag.pre=current.snapped[w.stable_id] or normal_rect(w.stable_id,drag.x,drag.y,drag.w,drag.h)
                if has_snap_tag(w,'{MAXIMIZED}') then
                    hl.dispatch(hl.dsp.window.tag({{window='stableid:'..w.stable_id,tag='-{MAXIMIZED}'}}))
                end
                if not drag.suppressed then
                    drag.suppressed=true
                    hl.dispatch(hl.dsp.event('hakuspace-drag-start'))
                end
            else
                drag.still=0
            end
        elseif drag.moving then
            if dw+dh>1 then
                reset_drag(false)
            else
                if dcx+dcy>=2 then
                    drag.still=99
                else
                    drag.still=drag.still+1
                end
                if drag.still>=3 then
                    local m=hl.get_monitor_at_cursor() or w.monitor
                    local scale=(m.scale and m.scale>0) and m.scale or 1
                    local mw,mh=m.width,m.height
                    local tr=m.transform
                    if tr==1 or tr==3 or tr==5 or tr==7 then mw,mh=mh,mw end
                    local lw=math.floor(mw/scale)
                    local res=m.reserved
                    local left_edge=m.x+res.left
                    local right_edge=m.x+lw-res.right
                    local top_edge=m.y+res.top
                    local edge_px=18
                    local corner_px=80
                    if c.x<=left_edge+edge_px then
                        current.snapped[w.stable_id]=drag.pre
                        snap_to_side(w,'left',m)
                    elseif c.x>=right_edge-edge_px then
                        current.snapped[w.stable_id]=drag.pre
                        snap_to_side(w,'right',m)
                    elseif c.y<=top_edge+edge_px and c.x>left_edge+corner_px and c.x<right_edge-corner_px then
                        current.snapped[w.stable_id]=drag.pre
                        set_maximize(w,'set',m)
                    elseif drag.was_snapped and drag.pre then
                        current.snapped[w.stable_id]=nil
                        local ax,ay,aw,ah=workarea_of(m)
                        if ax then
                            local rw=math.max(1,math.min(drag.pre.w,aw))
                            local rh=math.max(1,math.min(drag.pre.h+(current.extra[w.stable_id] or 0),ah))
                            local sel='stableid:'..w.stable_id
                            hl.dispatch(hl.dsp.window.resize({{window=sel,x=rw,y=rh}}))
                            local actual_w=w.size.x
                            local actual_h=w.size.y
                            local nx=math.floor(c.x-actual_w/2)
                            nx=math.max(ax,math.min(nx,ax+aw-actual_w))
                            local ny=math.max(ay,math.min(math.floor(w.at.y),ay+ah-actual_h))
                            hl.dispatch(hl.dsp.window.move({{window=sel,x=nx,y=ny}}))
                            current.ignore_drag_ticks=3
                        end
                    end
                    reset_drag(false)
                end
            end
        end
        drag.x=w.at.x; drag.y=w.at.y
        drag.w=w.size.x; drag.h=w.size.y
        drag.cx=c.x; drag.cy=c.y
    end
    local function drag_tick()
        if not current.drag_active or _G.hakuspace_window_policy~=current then return end
        drag_step()
        if current.drag_active and _G.hakuspace_window_policy==current then
            hl.timer(drag_tick, {{timeout=60, type='oneshot'}})
        end
    end
    hl.timer(drag_tick, {{timeout=60, type='oneshot'}})
    for _,d in ipairs({{'left','right','up','down'}}) do
        hl.unbind('SUPER + '..d)
        hl.bind('SUPER + '..d, function() snap_window(d) end)
    end
    hl.unbind('SUPER + F')
    hl.bind('SUPER + F', function() set_maximize(hl.get_active_window(), 'toggle') end)
    current.style='{style_revision}'
end
hl.config({{plugin={{hyprbars={{
    enabled=not _G.hakuspace_window_policy.bars_hidden,workspace_tag='{self.tag}',bar_height={style["height"]},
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

    def bars_hidden(self):
        try:
            with self.visibility_path.open("rb") as file:
                return file.read(1) == b"1"
        except FileNotFoundError:
            return False

    def verify_scope(self, style=None):
        if not self.scope_live():
            raise Failure("window_scope_unverified")
        enabled = self.session.json_ipc("getoption", "plugin:hyprbars:enabled")
        tag = self.session.json_ipc("getoption", "plugin:hyprbars:workspace_tag")
        expected_enabled = not self.bars_hidden()
        if enabled.get("bool") is not expected_enabled or tag.get("str") != self.tag:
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
    scope.drag_active=false
    if scope.drag and scope.drag.suppressed then
        scope.drag.suppressed=false
        hl.dispatch(hl.dsp.event('hakuspace-drag-end'))
    end
    scope.observer:remove()
    if scope.raise_observer then scope.raise_observer:remove() end
    if scope.close_observer then scope.close_observer:remove() end
    for _,rule in pairs({{scope.modal,scope.frame,scope.active,scope.inactive}}) do rule:set_enabled(false) end
    for _,d in ipairs({{'left','right','up','down'}}) do
        hl.unbind('SUPER + '..d)
        hl.bind('SUPER + '..d, hl.dsp.focus({{direction=d}}))
    end
    hl.unbind('SUPER + F')
    hl.bind('SUPER + F', hl.dsp.window.fullscreen({{mode='maximized',action='toggle'}}))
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

    def drain_scope_geometry(self, drain_closed=True):
        reply = self.session.ipc(
            "repl",
            f"local s=_G.hakuspace_window_policy; if not s or s.epoch~='{self.data['epoch']}' then return '' end; "
            "local out={}; "
            + ("for _,line in ipairs(s.closed_geom or {}) do out[#out+1]='C\\t'..line end; s.closed_geom={}; " if drain_closed else "")
            + "for id,extra in pairs(s.extra or {}) do if not s.snapped[id] then "
            "local w=hl.get_window('stableid:'..id); if w then "
            "out[#out+1]=table.concat({'S',id,math.floor(w.at.x),math.floor(w.at.y+extra),math.floor(w.size.x),math.floor(w.size.y-extra)}, '\\t') end end end; "
            + "for id,r in pairs(s.snapped or {}) do out[#out+1]=table.concat({'S',id,math.floor(r.x),math.floor(r.y),math.floor(r.w),math.floor(r.h)}, '\\t') end; "
            "return table.concat(out, '\\n')",
        )
        closed = []
        snapped = {}
        if not isinstance(reply, str) or not reply:
            return closed, snapped
        for line in reply.splitlines():
            parts = line.split("\t")
            if parts[0] == "C" and len(parts) == 8:
                try:
                    x, y, w, h = int(parts[2]), int(parts[3]), int(parts[4]), int(parts[5])
                except ValueError:
                    continue
                if w > 0 and h > 0 and parts[1]:
                    closed.append((parts[1], x, y, w, h, parts[6] == "1", parts[7]))
            elif parts[0] == "S" and len(parts) == 6 and WINDOW_ID.fullmatch(parts[1]):
                try:
                    x, y, w, h = int(parts[2]), int(parts[3]), int(parts[4]), int(parts[5])
                except ValueError:
                    continue
                if w > 0 and h > 0:
                    snapped[parts[1]] = {"at": [x, y], "size": [w, h]}
        return closed, snapped

    def record_geometries(self, clients=None, drain_closed=True):
        if self.geometry_path is None:
            return
        clients = clients if clients is not None else self.clients()
        classes = self.load_geometry()
        changed = False
        now = int(time.time())
        closed_rows, snapped = self.drain_scope_geometry(drain_closed=drain_closed)
        for cls, x, y, w, h, maximized, monitor in closed_rows:
            cls_key = cls.casefold()
            if cls_key not in EXCEPTION_CLASSES:
                entry = {"at": [x, y], "size": [w, h], "maximized": maximized, "monitor": monitor, "updated": now}
                prev_entry = classes.get(cls_key)
                if not prev_entry or any(prev_entry[k] != entry[k] for k in ("at", "size", "maximized", "monitor")):
                    classes[cls_key] = entry
                    changed = True
        for stable, record in self.data["windows"].items():
            if record["stage"] != "managed":
                continue
            client = clients.get(stable)
            if not client or not client["floating"] or not geometry_eligible(client):
                continue
            cls_key = client["class"].casefold()
            if not cls_key:
                continue
            prev = snapped.get(stable)
            maximized = client["fullscreen"] == 1 or has_tag(client, MAXIMIZED)
            if prev:
                at, size = prev["at"], prev["size"]
            elif maximized:
                existing = classes.get(cls_key)
                at = existing["at"] if existing else [int(client["at"][0]), int(client["at"][1])]
                size = existing["size"] if existing else [int(client["size"][0]), int(client["size"][1])]
            else:
                at = [int(client["at"][0]), int(client["at"][1])]
                size = [int(client["size"][0]), int(client["size"][1])]
            if min(size) <= 0:
                continue
            entry = {"at": at, "size": size, "maximized": maximized, "monitor": str(client.get("monitor", "")), "updated": now}
            prev_entry = classes.get(cls_key)
            if not prev_entry or any(prev_entry[k] != entry[k] for k in ("at", "size", "maximized", "monitor")):
                classes[cls_key] = entry
                changed = True
        if changed:
            self.save_geometry(classes)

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
        saved_geometries = self.load_geometry()
        occupied = {}
        offset = style["height"] if self.bars_hidden() else 0
        for other in clients.values():
            if other["floating"] and other["fullscreen"] != 1:
                key = (other["workspace"]["address"], other["class"].casefold())
                occupied.setdefault(key, []).append((other["at"][0], other["at"][1] + offset))
        monitors = {monitor["id"]: monitor for monitor in self.session.json_ipc("monitors")}
        for client in to_convert:
            stable = client["stableId"]
            monitor = monitors.get(client["monitor"])
            if monitor is None:
                raise Failure("monitor_unavailable")
            minimum = self.session.json_ipc("getprop", f"stableid:{stable}", "min_size")["min_size"]
            maximum = self.session.json_ipc("getprop", f"stableid:{stable}", "max_size")["max_size"]
            x, y, area_width, area_height = workarea(monitor, style["height"], style["border"])
            cls_key = client["class"].casefold()
            saved = saved_geometries.get(cls_key)
            restore_maximized = bool(saved and saved.get("maximized"))
            if saved:
                width, height = clamped_size((area_width, area_height), saved["size"], minimum, maximum)
                max_x = x + max(0, area_width - width)
                max_y = y + max(0, area_height - height)
                target_x = max(x, min(saved["at"][0], max_x))
                target_y = max(y, min(saved["at"][1], max_y))
                ws_occ = occupied.setdefault((client["workspace"]["address"], cls_key), [])
                for _ in range(8):
                    if any(abs(ox - target_x) < 12 and abs(oy - target_y) < 12 for ox, oy in ws_occ):
                        next_x = min(target_x + 28, max_x)
                        next_y = min(target_y + 28, max_y)
                        if next_x == target_x and next_y == target_y:
                            break
                        target_x, target_y = next_x, next_y
                    else:
                        break
                ws_occ.append((target_x, target_y))
            else:
                width, height = preferred_size((area_width, area_height), client, minimum, maximum)
                target_x = None
                target_y = None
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
            if saved:
                if restore_maximized:
                    place_lua = f"""
local tx={target_x}
local ty={target_y}
scope.snapped['{stable}']={{x=tx,y=ty,w=size.x,h=size.y}}
act('tag',{{tag='+{MAXIMIZED}'}})
act('resize',{{x={area_width},y={area_height}}})
act('move',{{x={x},y={y}}})
if not tag('{self.tag}') or not w.floating or w.workspace.addressable_name~={lua_string(record['workspace'])} then return 'placement unverified' end"""
                else:
                    place_lua = f"""
local x={target_x}
local y={target_y}
act('move',{{x=x,y=y}})
if math.abs(w.at.x-x)>2 or math.abs(w.at.y-y)>2 or not tag('{self.tag}')
    or w.workspace.addressable_name~={lua_string(record['workspace'])}
    or (size.x<={area_width} and w.at.x+w.size.x>{x + area_width + 2})
    or (size.y<={area_height} and w.at.y+w.size.y>{y + area_height + 2}) then return 'placement unverified' end"""
            else:
                place_lua = f"""
local x={x}+math.max(0, math.floor(({area_width}-size.x)/2))
local y={y}+math.max(0, math.floor(({area_height}-size.y)/2))
act('move',{{x=x,y=y}})
if math.abs(w.at.x-x)>2 or math.abs(w.at.y-y)>2 or not tag('{self.tag}')
    or w.workspace.addressable_name~={lua_string(record['workspace'])}
    or (size.x<={area_width} and w.at.x+w.size.x>{x + area_width + 2})
    or (size.y<={area_height} and w.at.y+w.size.y>{y + area_height + 2}) then return 'placement unverified' end"""
            result = self.mutate(self.window_guard(stable, record) + f"""
if unsafe() or w.floating or not w.accepts_input or w.workspace.addressable_name~={lua_string(record['workspace'])} then return 'skip' end
if tag('{self.tag}') then return 'foreign window tag' end
scope.tracked['{stable}']=true
act('tag',{{tag='+{self.tag}'}})
act('float',{{action='enable'}})
if not w.floating then return 'float failed' end
act('resize',{{x={width},y={height}}})
local size=w.size{place_lua}
scope.sync_bar(w)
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
        if ("fullscreen", "0") in events or (reload_seen and self.bars_hidden()):
            self.mutate(f"""
local scope=_G.hakuspace_window_policy
if not scope or scope.epoch~='{self.data["epoch"]}' then return 'missing scope' end
scope.sync_bars()
return 'done'
""")
        last_float = {}
        for name, value in events:
            if name == "changefloatingmode":
                addr, sep, flag = value.partition(",")
                if sep and flag in ("0", "1"):
                    last_float["0x" + addr] = flag
        for stable, record in self.data["windows"].items():
            mode = last_float.get(record["address"])
            if mode == "0" and record["stage"] == "managed":
                record["stage"] = "override"
                self.save()
                self.remove_tag(stable, record)
            elif mode == "1" and record["stage"] in ("managed", "override"):
                if (record["stage"] == "override"
                        or (self.directory / f"override-{stable}").exists()):
                    restored = self.restore_tag(stable, record)
                    if restored == "done" and record["stage"] != "managed":
                        record["stage"] = "managed"
                        self.save()
        previous_inset = previous_style["height"] + previous_style["border"]
        inset = style["height"] + style["border"]
        if inset > previous_inset and not self.bars_hidden():
            self.keep_titlebars_reachable(previous_inset, inset)
        if reload_seen or events:
            if events:
                self.record_geometries()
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
if tag('{MAXIMIZED}') then act('tag',{{tag='-{MAXIMIZED}'}}) end
if scope then scope.tracked['{stable}']=nil end
if tag('{self.tag}') then return 'tag removal failed' end
return 'done'
""", allow_skip=True)

    def restore_tag(self, stable, record):
        result = self.mutate(self.window_guard(stable, record) + f"""
if unsafe() or not w.floating or not w.accepts_input then return 'skip' end
if not tag('{self.tag}') then act('tag',{{tag='+{self.tag}'}}) end
if not tag('{self.tag}') then return 'tag restore failed' end
scope.overrides['{stable}']=nil
scope.tracked['{stable}']=true
scope.sync_bar(w)
return 'done'
""", allow_skip=True)
        if result == "done":
            override_file = self.directory / f"override-{stable}"
            if override_file.exists():
                override_file.unlink()
        return result


    def rollback(self):
        self.revoke()
        clients = self.clients()
        trusted_scope = self.scope_live()
        if trusted_scope:
            self.record_geometries(clients, drain_closed=True)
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
if tag('{MAXIMIZED}') then act('tag',{{tag='-{MAXIMIZED}'}}) end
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
