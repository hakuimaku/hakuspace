# HAKU-DESC: Parks and restores owned Hyprland windows by stable identity and publishes a shell snapshot.
# HAKU-META: {"v":1,"scope":"shared","kind":"library","domain":"session","interface":"hyprland_minimize.py"}
# HAKU-TAGS: hyprland, minimize, restore

import sys

from hyprland_window_policy import ADDRESS, MAXIMIZED, WINDOW_ID, Failure, eligible, has_tag, lua_string, session_clients


def window_snapshot(session, phase, epoch, policy=None):
    clients = session_clients(session)
    focused = session.json_ipc("activewindow").get("stableId")
    monitors = {monitor["id"]: monitor["name"] for monitor in session.json_ipc("monitors")}
    parked = policy.data["parked"] if policy else {}
    managed = policy.data["windows"] if policy else {}
    rows = []
    for stable, client in clients.items():
        if not client["mapped"] or (not client["acceptsInput"] and client["xwayland"] and not client["class"] and not client["title"]):
            continue
        entry = parked.get(stable)
        record = managed.get(stable)
        rows.append({
            "stableId": stable, "address": client["address"], "appId": client["class"],
            "title": client["title"], "activated": stable == focused, "minimized": entry is not None,
            "minimizable": bool(record and record["stage"] == "managed" and client["floating"] and eligible(client)),
            "workspace": entry["workspace"] if entry else client["workspace"]["address"],
            "monitor": entry["monitor"] if entry else monitors.get(client["monitor"], ""),
            "special": not entry and client["workspace"]["type"] == "special",
            "maximized": client["fullscreen"] == 1 or has_tag(client, MAXIMIZED), "fullscreen": client["fullscreen"] == 2,
            "fullscreenClient": client.get("fullscreenClient", 0),
            "xwayland": client["xwayland"],
        })
    return {"schema": 1, "phase": phase, "session": session.signature, "epoch": epoch, "windows": rows}


# Suspend compositor fullscreen while keeping client fullscreen active so switching back restores true fullscreen.
_SUSPEND_SIBLING_FULLSCREEN_LUA = """
if w.workspace then
    for _,other in ipairs(hl.get_windows()) do
        if other.mapped and other.stable_id~=w.stable_id
            and other.workspace and other.workspace.addressable_name==w.workspace.addressable_name
            and other.fullscreen==2 then
            hl.dispatch(hl.dsp.window.fullscreen_state({window='address:'..other.address,internal=0,client=2}))
        end
    end
end
"""

_RESTORE_TARGET_FULLSCREEN_LUA = """
if w.floating then hl.dispatch(hl.dsp.window.bring_to_top()) end
if w.fullscreen==0 and w.fullscreen_client==2 then
    hl.dispatch(hl.dsp.window.fullscreen_state({window='address:'..w.address,internal=2,client=2}))
end
"""


def unmanaged_action(session, stable, action):
    if not WINDOW_ID.fullmatch(stable):
        raise Failure("invalid_window_target")
    dispatch = "hl.dsp.focus" if action == "activate" else "hl.dsp.window.close"
    suspend_fs = _SUSPEND_SIBLING_FULLSCREEN_LUA if action == "activate" else ""
    restore_fs = _RESTORE_TARGET_FULLSCREEN_LUA if action == "activate" else ""
    result = session.ipc("repl", f"""
if _G.hakuspace_window_policy then return 'window policy active' end
local selected='stableid:{stable}'
local w=hl.get_window(selected)
if not w or not w.mapped then return 'window closed' end
{suspend_fs}
hl.dispatch({dispatch}({{window=selected}}))
{restore_fs}
return 'done'
""")
    if result != "done":
        raise Failure("window_action_unverified", result[:200])


class Minimize:
    def __init__(self, policy):
        self.policy = policy
        self.session = policy.session
        self.parked = policy.data["parked"]
        self.workspace = policy.holding

    def target(self, stable):
        if not WINDOW_ID.fullmatch(stable):
            raise Failure("invalid_window_target")
        client = self.policy.clients().get(stable)
        if not client or not client["mapped"]:
            raise Failure("window_closed")
        return client

    def minimize_button(self, address):
        stable = self.policy.data["first_addresses"].get(address) if ADDRESS.fullmatch(address) else None
        record = self.policy.data["windows"].get(stable)
        if not record or address != record["address"]:
            raise Failure("window_button_identity_unverified")
        self.minimize(stable)

    def minimize(self, stable):
        client = self.target(stable)
        record = self.policy.data["windows"].get(stable)
        prior = self.parked.get(stable)
        if prior:
            if prior["stage"] == "parked" and client["workspace"]["address"] == self.workspace:
                return
            raise Failure("minimize_pending")
        if not record or record["stage"] != "managed" or not client["floating"] or not eligible(client) or not has_tag(client, self.policy.tag):
            raise Failure("minimize_window_ineligible")
        monitors = {monitor["id"]: monitor for monitor in self.session.json_ipc("monitors")}
        origin = monitors.get(client["monitor"])
        if not origin:
            raise Failure("monitor_unavailable")
        entry = {
            "workspace": client["workspace"]["address"], "monitor": origin["name"],
            "at": client["at"], "size": client["size"], "stage": "parking",
        }
        self.parked[stable] = entry
        self.policy.save()
        allowed = ",".join(f"['{key}']=true" for key in self.parked)
        x, y = entry["at"]
        width, height = entry["size"]
        result = self.policy.mutate(self.policy.window_guard(stable, record) + f"""
if unsafe() or not w.accepts_input or not w.floating or not tag('{self.policy.tag}') or scope.overrides['{stable}']
    or w.workspace.addressable_name~={lua_string(entry['workspace'])} or not w.monitor or w.monitor.name~={lua_string(origin['name'])}
    or w.at.x~={x} or w.at.y~={y} or w.size.x~={width} or w.size.y~={height} then return 'skip' end
local holding={lua_string(self.workspace)}
for _,m in ipairs(hl.get_monitors({{all=true}})) do
    if m.active_special_workspace and m.active_special_workspace.addressable_name==holding then return 'visible holding workspace' end
end
local allowed={{{allowed}}}
for _,other in ipairs(hl.get_windows()) do
    if other.workspace and other.workspace.addressable_name==holding and not allowed[other.stable_id] then
        return 'foreign holding workspace member'
    end
end
act('move',{{workspace=holding,follow=false}})
if not w.workspace or w.workspace.addressable_name~=holding then return 'park move unverified' end
return 'done'
""", allow_skip=True)
        if result == "skip":
            del self.parked[stable]
            self.policy.save()
            raise Failure("window_changed")
        entry["stage"] = "parked"
        self.policy.save()

    def restore(self, stable, focus=False):
        entry = self.parked.get(stable)
        if not entry:
            if focus:
                self.activate(stable)
            return
        record = self.policy.data["windows"][stable]
        entry["stage"] = "restoring"
        self.policy.save()
        x, y = entry["at"]
        width, height = entry["size"]
        result = self.policy.mutate(self.policy.window_guard(stable, record, require_scope=False) + f"""
local origin={lua_string(entry['workspace'])}
local holding={lua_string(self.workspace)}
if not w.workspace or w.workspace.addressable_name~=holding then return 'skip' end
if not tag('{self.policy.tag}') or not w.floating or w.pinned or w.pin_fullscreened or w.fullscreen~=0
    or w.fullscreen_client~=0 or w.group or w.swallowing then return 'unsafe restore' end
act('move',{{workspace=origin,follow=false}})
if not w.workspace or w.workspace.addressable_name~=origin then return 'restore workspace unverified' end
if w.monitor and w.monitor.name=={lua_string(entry['monitor'])} then
    if w.size.x~={width} or w.size.y~={height} then act('resize',{{x={width},y={height}}}) end
    if w.at.x~={x} or w.at.y~={y} then act('move',{{x={x},y={y}}}) end
    if math.abs(w.at.x-{x})>2 or math.abs(w.at.y-{y})>2 or math.abs(w.size.x-{width})>2
        or math.abs(w.size.y-{height})>2 then return 'geometry degraded' end
else
    return 'geometry degraded'
end
if scope and scope.sync_bar then scope.sync_bar(w) end
return 'done'
""", allow_skip=True, extra_success=("geometry degraded",))
        del self.parked[stable]
        if result == "geometry degraded":
            self.policy.state["failure"] = self.policy.state["failure"] or "minimize_geometry_degraded"
            print(f"Hyprland restored window {stable} to its workspace with altered monitor or geometry", file=sys.stderr)
        self.policy.save()
        if focus and (result != "skip" or stable in self.policy.clients()):
            self.activate(stable)

    def activate(self, stable):
        client = self.target(stable)
        self.policy.mutate(self.policy.window_guard(stable, client, require_scope=False) + f"""
if not w.workspace or w.workspace.addressable_name=={lua_string(self.workspace)} then return 'skip' end
{_SUSPEND_SIBLING_FULLSCREEN_LUA}
hl.dispatch(hl.dsp.focus({{window=selected}}))
{_RESTORE_TARGET_FULLSCREEN_LUA}
return 'done'
""")

    def close(self, stable):
        client = self.target(stable)
        self.policy.mutate(self.policy.window_guard(stable, client, require_scope=False) + """
act('close',{})
return 'done'
""", allow_skip=True)

    def restore_all(self):
        failure = None
        for stable in list(self.parked):
            try:
                self.restore(stable)
            except (Failure, OSError) as exc:
                failure = failure or exc
        if failure:
            raise failure

    def reconcile_journal(self):
        if not self.parked:
            return
        clients = self.policy.clients()
        for stable, entry in list(self.parked.items()):
            client = clients.get(stable)
            if not client or client["workspace"]["address"] != self.workspace:
                del self.parked[stable]
            elif entry["stage"] == "parking":
                entry["stage"] = "parked"
            elif entry["stage"] == "restoring":
                self.restore(stable)
                continue
            else:
                continue
            self.policy.save()
