"""Exercise optional Agent checkout management and Hikai in an isolated home."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from test_settings_runtime import ROOT, RuntimeFixture, tools_available

SOURCE = os.environ.get("TENSEY_AGENT_TEST_SOURCE")


class AgentFixture(RuntimeFixture):
    def prepare(self):
        super().prepare()
        self.repo = self.home / ".local/share/hakuspace/tensey-agent"
        self.package = self.repo / "src/tensey_agent"
        shutil.copytree(Path(SOURCE) / "src/tensey_agent", self.package)
        self.cli = ["python3", "-I", "-B", self.package]
        shutil.copy2(ROOT / "tests/agent_fixture.qml", self.shell / "shell.qml")

    def stub_checkout_commands(self):
        self.env["TEST_PACKAGE"] = str(Path(SOURCE).resolve() / "src/tensey_agent")
        bin_dir = self.home / ".local/bin"
        self.env["PATH"] = str(bin_dir) + ":" + self.env["PATH"]
        git = bin_dir / "git"
        git.write_text("""#!/bin/bash
set -eu
if [[ $1 == clone ]]; then
    [[ $2 == --branch && $3 == main && $4 == -- && $5 == https://github.com/hakuimaku/tensey-agent.git ]]
    [[ ! -e "$HOME/offline" ]] || exit 1
    mkdir -p "$6/.git" "$6/src"
    cp -r "$TEST_PACKAGE" "$6/src/"
    exit
fi
case "$3" in
    remote) if [[ -e "$HOME/foreign" ]]; then echo foreign; else echo https://github.com/hakuimaku/tensey-agent.git; fi ;;
    branch) echo main ;;
    status) if [[ -e "$HOME/dirty" ]]; then echo modified; fi ;;
    pull)
        [[ $4 == --ff-only && $5 == origin && $6 == main && ! -e "$HOME/offline" ]]
        cp "$TEST_PACKAGE/__main__.py" "$2/src/tensey_agent/"
        ;;
    *) exit 1 ;;
esac
""")
        git.chmod(0o755)
        python = bin_dir / "python3"
        python.write_text("""#!/bin/bash
if [[ ${5:-} == status ]]; then
    state=stopped
    if [[ -e "$HOME/running" ]]; then state=ready; fi
    echo '{"version":1,"ok":true,"data":{"state":"'"$state"'"}}'
else
    exec /usr/bin/python3 "$@"
fi
""")
        python.chmod(0o755)

    def call(self, action, *args):
        return subprocess.check_output(
            [self.session.args[0], "ipc", "--pid", str(self.session.pid), "call", "agentTest", action, *args],
            env=self.env,
            text=True,
            timeout=4,
        ).strip()

    def ready(self):
        return self.wait_state(lambda state: state["ready"] and not state["busy"], "Agent operation")

    def settings(self, action):
        return json.loads(subprocess.check_output([*self.cli, "config", action], env=self.env))["data"]


@unittest.skipUnless(SOURCE and tools_available(), "Requires Tensey Agent source and Wayland test tools")
class AgentGuiTests(unittest.TestCase):
    def setUp(self):
        area = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.ui = self.enterContext(AgentFixture(area))
        self.ui.session = self.ui.start_shell(secondary=True)
        self.ui.ready()

    def test_all_fields_and_revision_conflict(self):
        ui = self.ui
        changes = {}
        restart = []
        for section, group in ui.settings("schema")["fields"].items():
            changes[section] = {}
            for key, field in group.items():
                current = field["default"]
                if field["restart_required"]:
                    restart.append(section + "." + key)
                if "enum" in field:
                    value = next(v for v in field["enum"] if v != current)
                elif field["type"] == "boolean":
                    value = not current
                elif field["type"] == "integer":
                    value = current + 1
                elif field["type"] == "number":
                    value = current / 2
                else:
                    value = {
                        "path": "models/test.gguf",
                        "server_bin": "bin/test",
                        "chat_template": "{{ message }}",
                        "system": 'Xin chào\n"Linux"',
                    }[key]
                changes[section][key] = value
        self.assertEqual(sum(map(len, changes.values())), 28)
        self.assertEqual(ui.call("edit", json.dumps(changes)), "ok")
        self.assertTrue(ui.ready()["dirty"])
        ui.call("save")
        state = ui.ready()
        self.assertFalse(state["dirty"], state)
        self.assertEqual(ui.settings("get")["values"], changes)
        for key in restart:
            self.assertIn(key, state["notice"])
        path = ui.home / ".config/tensey-agent/config.toml"
        before = path.read_bytes()
        self.assertEqual(ui.call("edit", '{"runtime":{"port":-1}}'), "ok")
        ui.call("save")
        self.assertTrue(ui.ready()["settingsError"])
        self.assertEqual(path.read_bytes(), before)
        path.write_bytes(before + b"# external edit\n")
        self.assertEqual(ui.call("edit", '{"runtime":{"port":8099}}'), "ok")
        ui.call("save")
        state = ui.ready()
        self.assertTrue(state["conflict"] and state["dirty"])
        self.assertEqual(path.read_bytes(), before + b"# external edit\n")
        ui.call("reload")
        self.assertFalse(ui.ready()["dirty"])

    def test_panel_closes_after_reveal(self):
        self.ui.call("openPanel")
        self.ui.wait_state(lambda state: state["open"] and state["reveal"] == 1, "Agent panel open")
        self.ui.call("closePanel")
        self.ui.wait_state(lambda state: not state["open"] and state["reveal"] == 0, "Agent panel closed")

    def test_records(self):
        ui = self.ui

        def run(*args):
            ui.call("records", json.dumps({"args": args}))
            state = ui.ready()
            self.assertEqual(state["error"], "")
            return state

        mid = run("memory", "add", None, "--note\nViệt Nam")["memories"][0]["id"]
        self.assertEqual(run("memory", "edit", mid, "edited")["memories"][0]["content"], "edited")
        self.assertEqual(run("memory", "delete", mid)["memories"], [])
        cid = json.loads(subprocess.check_output([*ui.cli, "conversation", "create", "--json"], env=ui.env))[
            "data"
        ]["id"]
        self.assertEqual(run("conversation", "rename", cid, "--test")["conversations"][0]["name"], "--test")
        self.assertEqual(run("conversation", "show", cid)["conversationId"], cid)
        self.assertEqual(run("conversation", "delete", cid)["conversations"], [])

    def test_stream_terminal_and_interruption(self):
        ui = self.ui
        entry = ui.package / "__main__.py"
        entry.rename(entry.with_name("real.py"))
        entry.write_text("""
from pathlib import Path
import json, os, signal, sys, time
if sys.argv[1] != "ask":
    real = str(Path(__file__).with_name("real.py"))
    os.execv(sys.executable, [sys.executable, "-I", "-B", real, *sys.argv[1:]])
prompt = sys.stdin.read()
def send(event, **kw):
    print(json.dumps(dict(version=1, event=event, **kw)), flush=True)
def cancel(*_):
    send("cancelled", history_saved=False, error=dict(code="cancelled", message="Cancelled", exit_code=130))
    sys.exit(130)
signal.signal(signal.SIGTERM, cancel)
send("start", conversation_id=int(sys.argv[-1]) if "--conversation" in sys.argv else None)
send("delta", channel="reasoning", text="thought")
send("delta", channel="content", text=prompt)
if prompt == "waiting":
    time.sleep(10)
elif prompt == "error":
    send("error", history_saved=False, error=dict(code="backend_error", message="Failed", exit_code=8))
    sys.exit(8)
elif prompt == "duplicate":
    send("done", history_saved=True, finish_reason="stop", usage=None)
    send("done", history_saved=True, finish_reason="stop", usage=None)
elif prompt != "eof":
    send("done", history_saved=prompt == "saved", finish_reason="stop", usage=None)
""")
        for text in ("saved", "unsaved", "waiting", "error", "eof", "duplicate"):
            ui.call("send", text)
            if text == "waiting":
                ui.wait_state(
                    lambda s: s["content"] == "waiting" and s["reasoning"] == "thought", "stream deltas"
                )
                ui.call("cancel")
            result = ui.ready()
            self.assertEqual(result["historySaved"], text == "saved", result)
            self.assertFalse(result["content"] or result["reasoning"])
            if text in ("saved", "unsaved"):
                self.assertEqual(result["messages"][-1]["reasoning"], "thought")
                self.assertEqual(result["messages"][-1]["text"], text)
            else:
                self.assertTrue(result["error"])
                self.assertEqual(result["messages"][-1]["role"], "user")
        self.assertEqual(ui.call("edit", '{"history":{"enabled":false}}'), "ok")
        ui.call("save")
        self.assertFalse(ui.ready()["dirty"])
        ui.call("send", "private")
        result = ui.ready()
        self.assertIsNone(result["conversationId"])
        self.assertFalse(result["historySaved"])
        self.assertEqual([row["text"] for row in result["messages"]], ["private", "private"])

    def test_optional_checkout_and_recovery(self):
        ui = self.ui
        ui.stop_shell()
        ui.stub_checkout_commands()
        shutil.rmtree(ui.repo)
        ui.session = ui.start_shell(secondary=True)
        ui.wait_state(lambda s: s["source"] == "missing", "first launch")
        self.assertEqual(ui.call("click", "agentCheckout"), "true")
        ui.ready()
        self.assertEqual(ui.call("edit", '{"runtime":{"port":8099}}'), "ok")
        shutil.rmtree(ui.repo)
        ui.call("reload")
        state = ui.wait_state(lambda s: s["source"] == "missing", "missing checkout")
        self.assertTrue(state["setup"])
        self.assertFalse(ui.repo.exists())

        def click(button="agentCheckout"):
            self.assertEqual(ui.call("click", button), "true")
            return ui.wait_state(lambda s: not s["busy"], button)

        state = click()
        self.assertTrue(state["ready"], state)
        entry = ui.package / "__main__.py"
        entry.write_text("from .cli import main")
        ui.call("reload")
        ui.wait_state(lambda s: s["source"] == "invalid", "old source")
        state = click()
        self.assertTrue(state["ready"], state)
        for issue in ("dirty", "foreign", "running"):
            flag = ui.home / issue
            flag.touch()
            state = click()
            self.assertTrue(state["gitError"], state)
            self.assertFalse(state["canReclone"])
            flag.unlink()

        (ui.home / "offline").touch()
        self.assertTrue(click()["canReclone"])
        previous = entry.stat().st_ino
        click("agentReclone")
        self.assertEqual(entry.stat().st_ino, previous)
        self.assertTrue(click("agentReclone")["gitError"])
        self.assertEqual(entry.stat().st_ino, previous)
        self.assertTrue(click()["canReclone"])
        (ui.home / "offline").unlink()
        click("agentReclone")
        self.assertTrue(click("agentReclone")["ready"])
        self.assertNotEqual(entry.stat().st_ino, previous)
        self.assertFalse((ui.home / ".local/bin/tensey-agent").exists())
