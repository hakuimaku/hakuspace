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

    def stub_runtime_status(self, running_context=None):
        entry = self.package / "__main__.py"
        entry.rename(entry.with_name("real.py"))
        entry.write_text(f"""
import json, os, sys, tomllib
from pathlib import Path

if sys.argv[1:] != ["--json", "status"]:
    real = str(Path(__file__).with_name("real.py"))
    os.execv(sys.executable, [sys.executable, "-I", "-B", real, *sys.argv[1:]])

home = Path.home()
ctx = tomllib.loads((home / ".config/tensey-agent/config.toml").read_text())["runtime"]["ctx_size"]
with (home / "status-calls").open("a") as output:
    print(ctx, file=output)
running = {running_context!r}
if running is not None and ctx != running:
    error = dict(code="restart_required", message="Runtime settings changed", exit_code=6)
    print(json.dumps(dict(version=1, ok=False, error=error)))
    sys.exit(6)
print(json.dumps(dict(version=1, ok=True, data=dict(state="stopped" if running is None else "ready"))))
""")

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

    def stub_thermal_runtime(self):
        entry = self.package / "__main__.py"
        entry.rename(entry.with_name("real.py"))
        entry.write_text("""
from pathlib import Path
import json, os, signal, sys, time

home = Path.home()
args = sys.argv[1:]
runtime = home / 'test-runtime'
snapshot = home / 'test-thermal'

def wait_for(name):
    deadline = time.monotonic() + 12
    while not (home / name).exists():
        if time.monotonic() > deadline:
            raise RuntimeError('Fixture timed out: ' + name)
        time.sleep(0.02)

def result(data):
    print(json.dumps(dict(version=1, ok=True, data=data)))

def error(code, message, status):
    print(json.dumps(dict(version=1, ok=False, error=dict(code=code, message=message, exit_code=status))))
    sys.exit(status)

def sample():
    return json.loads(snapshot.read_text()) if runtime.exists() and snapshot.exists() else dict(
        state='unknown', reason='runtime_stopped' if not runtime.exists() else 'snapshot_unavailable',
        runtime_token=None, sampled_at_monotonic=None)

def event(event, **fields):
    print(json.dumps(dict(version=1, event=event, **fields)), flush=True)

if args == ['--json', 'thermal', 'status']:
    if (home / 'thermal-unsupported').exists():
        error('invalid_request', 'Unknown command thermal', 2)
    data = sample()
    if (home / 'hold-poll').exists():
        (home / 'poll-captured').touch()
        wait_for('release-poll')
    result(data)
elif args == ['--json', 'status']:
    result(dict(state='ready', model_path='/models/mock.gguf', pid=100) if runtime.exists() else dict(state='stopped'))
elif args == ['--json', 'stop']:
    (home / 'stop-invoked').touch()
    wait_for('stop-release')
    if (home / 'stop-timeout').exists():
        error('timeout', 'Runtime did not release its lock', 9)
    if (home / 'stop-error').exists():
        error('runtime_error', 'Shutdown could not be verified', 7)
    runtime.unlink(missing_ok=True)
    result(dict(state='stopped'))
elif args[0] == 'ask':
    signal.signal(signal.SIGTERM, lambda *_: (home / 'unexpected-signal').touch())
    prompt = sys.stdin.read()
    (home / 'ask-args').write_text(json.dumps(args))
    runtime.touch()
    event('start', conversation_id=int(args[-1]) if '--conversation' in args else None)
    if '--thermal-events' in args:
        event('thermal', thermal=sample())
    wait_for('allow-delta')
    event('delta', channel='reasoning', text='reasoning')
    event('delta', channel='content', text='partial reply')
    if prompt == 'transitions':
        wait_for('allow-recovery')
        event('thermal', thermal=sample())
        wait_for('allow-critical')
        event('thermal', thermal=sample())
    wait_for('allow-terminal')
    if (home / 'cancelled-stream').exists():
        event('thermal', thermal=json.loads((home / 'late-thermal').read_text()))
        event('cancelled', history_saved=False, error=dict(code='cancelled', message='Cancelled', exit_code=130))
        sys.exit(130)
    event('done', history_saved=False, finish_reason='stop', usage=None)
else:
    real = str(Path(__file__).with_name('real.py'))
    os.execv(sys.executable, [sys.executable, '-I', '-B', real, *args])
""")

    def thermal_sample(self, now, *, state="warning", temp=84, duration=3, critical=False):
        sensor = {
            "driver": "coretemp",
            "device": "hwmon5",
            "input": "temp1_input",
            "label": "Package id 0",
            "temperature_c": temp,
            "critical_alarm": False,
        }
        critical_sensor = sensor | {"input": "temp2_input", "label": "Core 0", "critical_alarm": True}
        data = {
            "state": state,
            "runtime_token": "test-runtime",
            "sampled_at_monotonic": now,
            "temperature_c": temp,
            "warning_threshold_c": 82,
            "duration_seconds": duration,
            "sensor": sensor,
            "warning_sensor": sensor if state == "warning" else None,
            "critical_sensor": critical_sensor if critical else None,
        }
        path = self.home / "test-thermal"
        pending = path.with_suffix(".tmp")
        pending.write_text(json.dumps(data))
        pending.replace(path)
        return data

    def thermal_view(self):
        return json.loads(self.call("thermalView"))


@unittest.skipUnless(SOURCE and tools_available(), "Requires Tensey Agent source and Wayland test tools")
class AgentGuiTests(unittest.TestCase):
    def setUp(self):
        area = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.ui = self.enterContext(AgentFixture(area))
        self.ui.session = self.ui.start_shell(secondary=True)
        self.ui.ready()

    def test_all_fields_and_revision_conflict(self):
        ui = self.ui
        ui.stub_runtime_status()
        changes = {}
        for section, group in ui.settings("schema")["fields"].items():
            changes[section] = {}
            for key, field in group.items():
                current = field["default"]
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
                    }.get(key, current + " test")
                changes[section][key] = value
        self.assertEqual(ui.call("edit", json.dumps(changes)), "ok")
        self.assertTrue(ui.ready()["dirty"])
        ui.call("save")
        state = ui.ready()
        self.assertFalse(state["dirty"], state)
        self.assertEqual(ui.settings("get")["values"], changes)
        self.assertEqual(state["runtime"]["state"], "stopped")
        self.assertEqual(state["notice"], "Saved.")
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

    def test_opening_settings_releases_agent(self):
        ui = self.ui
        ui.call("openPanel")
        ui.wait_state(lambda s: s["open"] and s["reveal"] == 1, "Agent panel open")
        ui.call("openSettings")
        state = ui.wait_state(lambda s: not s["open"] and s["reveal"] == 0, "Agent panel closed")
        self.assertTrue(state["settings"])
        self.assertEqual(state["owner"], "settings")

    def test_runtime_controls_and_toolbar_hover(self):
        ui = self.ui
        for state, actions in (
            ("stopped", "Start,Refresh,Doctor"),
            ("restart required", "Stop,Restart,Refresh,Doctor"),
            ("ready", "Stop,Restart,Refresh,Doctor"),
        ):
            self.assertEqual(ui.call("runtimeActions", state), actions)

        def highlighted(name):
            state = json.loads(ui.call("hoverState", name))
            return state["hovered"] and state["accent"] and state["opacity"] == 1 and abs(state["scale"] - 1.05) < 0.001

        for name in ("agentRuntime", "New conversation", "Conversations", "Shared memory", "Quick settings", "Close"):
            self.assertEqual(ui.call("hover", name), "true")
            ui.wait_for(lambda name=name: highlighted(name), f"{name} hover")

    def test_markdown_preview_renders_commonmark_and_gfm(self):
        ui = self.ui
        markdown = (
            "# Heading\n\n**bold** and *italic* and ~~strike~~\n\n"
            "> Quote with [a link](https://example.com/)\n\n"
            "- [x] Done\n- [ ] Pending\n\n"
            "| Name | Value |\n| --- | --- |\n| A | 42 |\n\n"
            "```python\nprint(42)\n```"
        )
        ui.call("seedMarkdown", markdown)
        answer = json.loads(ui.wait_for(lambda: ui.call("markdownPreview", "false"), "rendered Markdown"))
        self.assertEqual(answer["promptPlaceholder"], "")
        for text in ("Heading", "bold and italic and strike", "Quote with a link", "Done", "Pending"):
            self.assertIn(text, answer["plain"])
        for source in ("# Heading", "**bold**"):
            self.assertNotIn(source, answer["plain"])
            self.assertIn(source, answer["markdown"])
        self.assertIn("https://example.com/", answer["markdown"])
        self.assertIn("|", answer["markdown"])
        self.assertIn("[x]", answer["markdown"])
        self.assertEqual(answer["blocks"], ["print(42)\n"])
        self.assertNotIn("print(42)", answer["plain"])
        self.assertEqual(json.loads(ui.call("copyResponse", "false", "0")), "print(42)\n")
        self.assertEqual(json.loads(ui.call("copyResponse", "false", "-1")), markdown)

    def test_markdown_code_blocks_keep_cpp_and_unfinished_fences_verbatim(self):
        ui = self.ui
        code = (
            "#include <vector>\n\nvoid bubbleSort(std::vector<int>& arr) {\n"
            "    // Đổi chỗ nếu cần\n"
            "    if (arr[0] > arr[1]) std::swap(arr[0], arr[1]);\n"
            '    std::cout << "~~~ **a** &#x20; \\n";\n}\n'
        )
        tail = "before\n```\nafter"
        markdown = f"### Bubble Sort\n\n```cpp\n{code}```\n\n**Giải thích**\n\n~~~~md\n{tail}"
        ui.call("seedMarkdown", markdown)
        answer = json.loads(ui.wait_for(lambda: ui.call("markdownPreview", "false"), "two code blocks"))
        self.assertEqual(answer["plain"], "Bubble Sort\nGiải thích")
        self.assertEqual(answer["blocks"], [code, tail])
        for i, expected in enumerate((code, tail)):
            self.assertEqual(json.loads(ui.call("copyResponse", "false", str(i))), expected)
        self.assertEqual(json.loads(ui.call("copyResponse", "false", "-1")), markdown)

    def test_transcript_restores_compact_right_bubble_and_assistant_avatar(self):
        ui = self.ui
        ui.call("seedTranscript")
        layout = json.loads(ui.wait_for(lambda: ui.call("transcriptLayout"), "transcript delegates"))
        self.assertEqual(layout["rightGap"], 0)
        self.assertGreater(layout["bubbleWidth"], 0)
        self.assertLess(layout["bubbleWidth"], layout["rowWidth"] / 2)
        self.assertTrue(layout["avatarVisible"])
        self.assertGreater(layout["responseX"], 0)
        self.assertFalse(layout["footerVisible"])

    def test_composer_scrolls_multiline_prompt_without_displacing_transcript(self):
        ui = self.ui
        ui.call("quickPanelSize", "646", "396")
        ui.call("seedTranscript")
        before = json.loads(ui.call("composerLayout"))
        self.assertEqual(before["width"] + 2 * before["left"], 646)
        self.assertGreater(before["rowGap"], 0)
        self.assertEqual(before["bottom"], before["right"])
        self.assertGreater(before["bottom"], 0)
        prompt = "one\ntwo\nthree\nfour"
        ui.call("compose", prompt)

        def scrolled():
            layout = json.loads(ui.call("composerLayout"))
            return layout if layout["scrollY"] > 0 else None

        after = ui.wait_for(scrolled, "prompt scroll after Shift+Enter")
        self.assertEqual(after["text"], prompt + "\nx")
        self.assertEqual(after["height"], before["height"])
        self.assertEqual(after["transcriptHeight"], before["transcriptHeight"])

    def test_quick_settings_fit_720p_panel(self):
        ui = self.ui
        ui.call("quickPanelSize", "646", "396")
        self.assertEqual(ui.call("quickOpen"), "true")
        ui.wait_for(lambda: ui.call("quickVisible") == "true", "720p quick settings open")
        layout = json.loads(ui.call("quickLayout"))
        self.assertEqual(layout["columns"], 2)
        self.assertGreater(layout["firstSlider"], 100)
        self.assertLess(layout["bottom"], layout["viewport"])

    def test_quick_settings_apply_one_batch_and_preserve_drafts(self):
        ui = self.ui
        ui.stub_runtime_status(4095)
        self.assertEqual(ui.call("quickOpen"), "true")
        ui.wait_for(lambda: ui.call("quickVisible") == "true", "quick settings open")
        self.assertEqual(ui.call("quickOpen"), "true")
        ui.wait_for(lambda: ui.call("quickVisible") == "false", "quick settings closed")
        self.assertEqual(ui.call("quickOpen"), "true")
        ui.ready()
        position = ui.call("quickPosition")
        self.assertEqual(ui.call("hover", "Close"), "true")
        self.assertEqual(ui.call("quickPosition"), position)

        def quick(key):
            return json.loads(ui.call("quickState", key))

        self.assertFalse(quick("threads")["apply"])
        initial = ui.settings("get")
        fields = (
            ("threads", "runtime", 7),
            ("gpu_layers", "runtime", 2),
            ("ctx_size", "runtime", 8192),
            ("batch_size", "runtime", 256),
            ("reasoning", "runtime", "on"),
            ("reasoning_budget", "runtime", 512),
            ("max_tokens", "inference", 256),
        )
        for key, _, value in fields:
            self.assertEqual(ui.call("quickEdit", key, str(value)), "true")
            self.assertEqual(str(quick(key)["value"]), str(value))
            self.assertEqual(ui.call("quickPosition"), position)
        self.assertTrue(ui.ready()["dirty"])
        self.assertEqual(ui.settings("get")["revision"], initial["revision"])
        self.assertEqual(ui.call("quickOpen"), "true")
        ui.wait_for(lambda: ui.call("quickVisible") == "false", "close with draft")
        self.assertEqual(ui.call("quickOpen"), "true")
        ui.wait_for(lambda: ui.call("quickVisible") == "true", "reopen with draft")
        self.assertEqual(quick("threads")["value"], "7")
        self.assertEqual(quick("reasoning")["value"], "on")
        self.assertEqual(ui.call("quickApply"), "true")
        saved = ui.ready()
        self.assertIn("Restart", saved["notice"])
        self.assertFalse(saved["dirty"])
        self.assertFalse(quick("threads")["apply"])
        values = ui.settings("get")["values"]
        for key, section, value in fields:
            self.assertEqual(values[section][key], value)
        self.assertEqual(ui.call("wheelQuickSlider"), "true")
        self.assertEqual(quick("threads")["value"], "7")
        self.assertEqual(ui.call("quickSlide", "threads"), "true")
        slider = quick("threads")
        self.assertTrue(slider["enabled"] and slider["apply"])
        self.assertGreater(int(slider["value"]), 7)
        self.assertEqual(ui.settings("get")["values"]["runtime"]["threads"], 7)
        self.assertEqual(ui.call("quickEdit", "max_tokens", "-1"), "true")
        self.assertEqual(ui.call("quickApply"), "true")
        self.assertTrue(ui.ready()["settingsError"])
        self.assertEqual(ui.settings("get")["values"], values)
        self.assertEqual(quick("threads")["value"], slider["value"])
        self.assertEqual(ui.call("quickEdit", "max_tokens", "128"), "true")
        self.assertEqual(ui.call("quickApply"), "true")
        self.assertFalse(ui.ready()["dirty"])
        self.assertEqual(ui.settings("get")["values"]["runtime"]["threads"], int(slider["value"]))

    def test_restoring_running_context_clears_restart_without_restarting(self):
        ui = self.ui
        ui.stub_runtime_status(4095)
        calls = ui.home / "status-calls"
        self.assertEqual(ui.call("edit", '{"runtime":{"ctx_size":3343}}'), "ok")
        self.assertEqual(ui.ready()["notice"], "Unsaved changes")
        self.assertFalse(calls.exists())
        ui.call("save")
        changed = ui.ready()
        self.assertEqual(changed["runtime"]["state"], "restart required")
        self.assertIn("Restart", changed["notice"])

        self.assertEqual(ui.call("quickOpen"), "true")
        ui.wait_for(lambda: ui.call("quickVisible") == "true", "quick settings open")
        ui.ready()
        self.assertEqual(ui.call("quickEdit", "ctx_size", "4095"), "true")
        draft = ui.ready()
        self.assertEqual(draft["notice"], "Unsaved changes")
        self.assertEqual(draft["runtime"]["state"], "restart required")
        self.assertEqual(ui.call("quickApply"), "true")
        restored = ui.ready()
        self.assertEqual(restored["runtime"]["state"], "ready")
        self.assertEqual(restored["error"], "")
        self.assertEqual(restored["notice"], "Saved.")

        self.assertEqual(ui.call("quickEdit", "max_tokens", "128"), "true")
        self.assertEqual(ui.call("quickApply"), "true")
        self.assertEqual(ui.ready()["runtime"]["state"], "ready")
        self.assertEqual(calls.read_text().splitlines(), ["3343", "4095"])

    def test_quick_settings_guard_shared_drafts_and_conflicts(self):
        ui = self.ui
        self.assertEqual(ui.call("quickOpen"), "true")
        ui.wait_for(lambda: ui.call("quickVisible") == "true", "quick settings open")
        ui.ready()
        self.assertEqual(ui.call("edit", '{"runtime":{"port":8099}}'), "ok")
        self.assertEqual(ui.call("quickEdit", "max_tokens", "256"), "true")
        self.assertEqual(ui.call("quickApply"), "false")
        self.assertTrue(ui.ready()["dirty"])
        self.assertNotEqual(ui.settings("get")["values"]["runtime"]["port"], 8099)
        ui.call("save")
        self.assertFalse(ui.ready()["dirty"])
        values = ui.settings("get")["values"]
        self.assertEqual(values["runtime"]["port"], 8099)
        self.assertEqual(values["inference"]["max_tokens"], 256)

        path = ui.home / ".config/tensey-agent/config.toml"
        external = path.read_bytes() + b"# external update\n"
        path.write_bytes(external)
        self.assertEqual(ui.call("quickEdit", "max_tokens", "128"), "true")
        self.assertEqual(ui.call("quickApply"), "true")
        state = ui.ready()
        self.assertTrue(state["dirty"] and state["conflict"])
        self.assertEqual(path.read_bytes(), external)
        quick = json.loads(ui.call("quickState", "max_tokens"))
        self.assertEqual(quick["value"], "128")
        self.assertEqual(quick["label"], "Discard and reload")
        self.assertEqual(ui.call("quickApply"), "true")
        self.assertFalse(ui.ready()["dirty"])
        self.assertEqual(json.loads(ui.call("quickState", "max_tokens"))["value"], "256")
        self.assertEqual(path.read_bytes(), external)

    def test_runtime_performance_samples_selected_process(self):
        ui = self.ui
        (ui.home / ".local/bin/sysstats_snapshot.sh").symlink_to(ROOT / "src/core/hikai/sysstats_snapshot.sh")
        ui.call("runtimePerformance", str(os.getpid()))
        def samples():
            return json.loads(ui.call("performanceState"))["samples"]

        ui.wait_for(lambda: len(samples()) >= 2, "runtime performance samples")
        values = samples()
        self.assertGreater(values[-1]["ram"], 0)
        self.assertTrue(0 <= values[-1]["cpu"] <= 100)
        ui.call("runtimePerformance", "0")
        ui.wait_for(lambda: samples() and samples()[-1]["ram"] is None, "missing runtime process")
        self.assertTrue(all(sample["cpu"] is None and sample["ram"] is None for sample in samples()))
        ui.call("stopPerformance")
        self.assertEqual(json.loads(ui.call("performanceState")), {"sampling": False, "samples": []})

    def test_slider_range_and_snap_are_ui_only(self):
        ui = self.ui
        ctx = "runtime.ctx_size"
        default = ui.settings("schema")["fields"]["runtime"]["ctx_size"]["default"]
        self.assertEqual(ui.call("range", ctx, "32768"), "32768")
        self.assertEqual(ui.call("range", ctx, "-1"), "32768")
        self.assertFalse(ui.ready()["dirty"])
        self.assertEqual(ui.call("drag", ctx, "12000"), "12000")
        self.assertEqual(ui.call("drag", ctx, str(default + 1)), str(default))
        self.assertFalse(ui.ready()["dirty"])
        self.assertEqual(ui.call("range", "inference.top_p", "2"), "")
        self.assertEqual(ui.call("drag", "inference.temperature", "1.25"), "1.25")
        self.assertEqual(ui.call("edit", json.dumps({"runtime": {"ctx_size": default + 1}})), "ok")
        ui.call("save")
        self.assertFalse(ui.ready()["dirty"])
        saved = ui.settings("get")["values"]
        self.assertEqual(saved["runtime"]["ctx_size"], default + 1)
        self.assertEqual(saved["inference"]["temperature"], 1.25)
        ui.call("reload")
        ui.ready()
        self.assertEqual(ui.call("range", ctx, "invalid"), "32768")

    def test_records(self):
        ui = self.ui
        ui.call("openMemory")
        ui.ready()

        def capacity():
            return json.loads(ui.call("memoryCapacityView"))

        def run(*args):
            ui.call("records", json.dumps({"args": args}))
            state = ui.ready()
            self.assertEqual(state["error"], "")
            return state

        self.assertEqual(capacity(), {"text": "0 / 512 tokens · 512 remaining", "measured": True})
        mid = run("memory", "add", None, "--note\nViệt Nam")["memories"][0]["id"]
        view = capacity()
        self.assertIn("Token count unavailable", view["text"])
        self.assertFalse(view["measured"])
        self.assertEqual(run("memory", "edit", mid, "edited")["memories"][0]["content"], "edited")
        self.assertEqual(run("memory", "delete", mid)["memories"], [])
        self.assertEqual(capacity(), {"text": "0 / 512 tokens · 512 remaining", "measured": True})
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
if prompt == "waiting":
    for piece in ("**waiting**\\n\\n``", "`cpp\\n", "#include <vector>\\n", "    int n = 3;"):
        send("delta", channel="content", text=piece)
        time.sleep(0.08)
    time.sleep(10)
else:
    send("delta", channel="content", text=prompt)
if prompt == "length":
    send("done", history_saved=False, finish_reason="length", usage=None,
         memory=dict(status="over_budget", used_tokens=0, budget_tokens=512))
elif prompt == "error":
    send("error", history_saved=False, error=dict(code="backend_error", message="Failed", exit_code=8))
    sys.exit(8)
elif prompt == "duplicate":
    send("done", history_saved=True, finish_reason="stop", usage=None)
    send("done", history_saved=True, finish_reason="stop", usage=None)
elif prompt == "saved":
    send("done", history_saved=True, finish_reason="stop", usage=None,
         memory=dict(status="used", used_tokens=46, budget_tokens=512))
elif prompt != "eof":
    send("done", history_saved=False, finish_reason="stop", usage=None)
""")
        partial = "#include <vector>\n    int n = 3;"
        waiting = "**waiting**\n\n```cpp\n" + partial
        for text in ("saved", "unsaved", "waiting", "length", "error", "eof", "duplicate"):
            ui.call("send", text)
            if text == "waiting":
                ui.wait_state(
                    lambda s: s["content"] == waiting and s["reasoning"] == "thought", "stream deltas"
                )

                def preview_ready():
                    view = json.loads(ui.call("markdownPreview", "true") or "{}")
                    return view if view.get("blocks") == [partial] else None

                live = ui.wait_for(preview_ready, "open code fence in live Markdown")
                self.assertEqual(live["plain"], "waiting")
                self.assertEqual(json.loads(ui.call("copyResponse", "true", "0")), partial)
                ui.call("cancel")
            result = ui.ready()
            self.assertEqual(result["historySaved"], text == "saved", result)
            self.assertFalse(result["content"] or result["reasoning"])
            last = result["messages"][-1]
            if text in ("saved", "unsaved", "waiting", "length"):
                self.assertFalse(result["error"])
                self.assertEqual(last["reasoning"], "thought")
                self.assertEqual(last["text"], waiting if text == "waiting" else text)
                expected = {
                    "waiting": "Cancelled",
                    "length": "Output limit reached\nShared profile skipped · over token budget",
                    "saved": "Shared profile included · 46 tokens",
                }.get(text, "")
                self.assertEqual(last["notice"], expected)
                if text == "waiting":
                    view = json.loads(ui.wait_for(lambda: ui.call("markdownPreview", "false"), "cancelled turn"))
                    self.assertEqual(view["notices"], ["Cancelled"])
                    self.assertEqual(view["blocks"], [partial])
                    self.assertEqual(json.loads(ui.call("copyResponse", "false", "0")), partial)
                    self.assertEqual(json.loads(ui.call("copyResponse", "false", "-1")), waiting)
            else:
                self.assertTrue(result["error"])
                self.assertEqual(last["role"], "error")
                self.assertTrue(last["notice"])
                self.assertFalse(last["text"] or last["reasoning"])
        self.assertIn(waiting, [row["text"] for row in result["messages"]])
        self.assertEqual(ui.call("edit", '{"history":{"enabled":false}}'), "ok")
        ui.call("save")
        self.assertFalse(ui.ready()["dirty"])
        ui.call("send", "private")
        result = ui.ready()
        self.assertIsNone(result["conversationId"])
        self.assertFalse(result["historySaved"])
        self.assertEqual([row["text"] for row in result["messages"]], ["private", "private"])

    def test_thermal_warning_recovery_and_critical_during_stream(self):
        ui = self.ui
        ui.stub_thermal_runtime()
        ui.thermal_sample(1)
        ui.call("send", "transitions")
        ui.wait_for(lambda: ui.thermal_view()["enabled"], "thermal warning before first token")
        before = ui.call("state")
        self.assertEqual(json.loads(before)["content"], "")
        self.assertIn("--thermal-events", json.loads((ui.home / "ask-args").read_text()))
        view = ui.thermal_view()
        self.assertEqual(view["buttonText"], "Stop model")
        self.assertEqual(view["readings"], "CPU 84 °C · Threshold 82 °C · Duration 3 s")
        self.assertIn("Package id 0 · coretemp/hwmon5/temp1_input", view["source"])
        self.assertLessEqual(view["bannerBottom"], view["transcriptTop"])
        (ui.home / "allow-delta").touch()
        ui.wait_state(lambda state: state["content"] == "partial reply", "response with active warning")

        ui.thermal_sample(2, state="normal", temp=75, duration=0)
        (ui.home / "allow-recovery").touch()
        ui.wait_for(lambda: not ui.thermal_view()["visible"], "thermal recovery in stream")
        ui.thermal_sample(3, temp=91, critical=True)
        (ui.home / "allow-critical").touch()
        ui.wait_for(lambda: ui.thermal_view()["title"] == "Critical CPU thermal alarm", "critical warning in stream")
        self.assertIn("Warning source Core 0", ui.thermal_view()["source"])
        ui.thermal_sample(4, temp=94, duration=5, critical=True)
        ui.wait_for(lambda: "94 °C" in ui.thermal_view()["readings"], "periodic refresh of active warning")
        self.assertIn("Duration 5 s", ui.thermal_view()["readings"])
        (ui.home / "allow-terminal").touch()
        result = ui.ready()
        self.assertFalse(result["error"])
        self.assertEqual([row["text"] for row in result["messages"]], ["transitions", "partial reply"])
        self.assertEqual(result["messages"][-1]["reasoning"], "reasoning")
        self.assertFalse(result["messages"][-1]["notice"])

    def test_busy_thermal_stop_keeps_partial_turn_and_ignores_late_telemetry(self):
        ui = self.ui
        ui.stub_thermal_runtime()
        initial = ui.thermal_sample(1)
        (ui.home / "late-thermal").write_text(json.dumps(initial | {"sampled_at_monotonic": 6}))
        (ui.home / "allow-delta").touch()
        ui.call("send", "busy stop")
        ui.wait_state(lambda state: state["content"] == "partial reply", "partial answer before Stop")
        ui.wait_for(lambda: ui.thermal_view()["enabled"], "enabled warning Stop")
        (ui.home / "hold-poll").touch()
        ui.wait_for((ui.home / "poll-captured").exists, "in-flight thermal status")

        self.assertEqual(ui.call("clickThermalStop", "false"), "true")
        ui.wait_for((ui.home / "stop-invoked").exists, "separate Stop command")
        self.assertTrue(ui.thermal_view()["stopping"])
        self.assertEqual(ui.thermal_view()["title"], "Stopping model…")
        self.assertFalse(ui.thermal_view()["enabled"])
        ui.call("send", "keep this draft")
        self.assertEqual(ui.thermal_view()["draft"], "keep this draft")
        self.assertEqual(json.loads(ui.call("state"))["content"], "partial reply")
        (ui.home / "stop-release").touch()
        ui.wait_state(lambda state: state["runtime"].get("state") == "stopped", "confirmed Stop result")
        (ui.home / "release-poll").touch()
        (ui.home / "cancelled-stream").touch()
        (ui.home / "allow-terminal").touch()
        result = ui.ready()
        self.assertEqual(result["runtime"].get("state"), "stopped")
        self.assertFalse(result["error"] or result["historySaved"])
        self.assertEqual([row["text"] for row in result["messages"]], ["busy stop", "partial reply"])
        self.assertEqual(result["messages"][-1]["notice"], "Cancelled")
        self.assertEqual(result["messages"][-1]["reasoning"], "reasoning")
        self.assertEqual(ui.thermal_view()["draft"], "keep this draft")
        self.assertFalse(ui.thermal_view()["visible"] or (ui.home / "unexpected-signal").exists())
        raw = subprocess.check_output(
            [*ui.cli, "conversation", "show", str(result["conversationId"]), "--json"], env=ui.env
        )
        self.assertEqual(json.loads(raw)["data"]["turns"], [])

    def test_stop_timeout_keeps_stream_and_idle_stop_requires_success(self):
        ui = self.ui
        ui.stub_thermal_runtime()
        ui.thermal_sample(1, state="normal", temp=52, duration=0)
        (ui.home / "stop-timeout").touch()
        ui.call("send", "continue after timeout")
        ui.wait_for(lambda: ui.thermal_view()["enabled"], "busy Stop before first delta")
        self.assertFalse(ui.thermal_view()["visible"])
        self.assertEqual(ui.call("clickThermalStop", "true"), "true")
        ui.wait_for((ui.home / "stop-invoked").exists, "Stop reaches CLI")
        (ui.home / "stop-release").touch()
        ui.wait_for(lambda: ui.thermal_view()["error"], "Stop timeout status")
        self.assertIn("did not release", ui.thermal_view()["error"])
        self.assertFalse(ui.thermal_view()["stopping"])
        active = json.loads(ui.call("state"))
        self.assertEqual(active["operation"], "ask")
        self.assertFalse(active["error"])
        self.assertNotEqual(active["runtime"].get("state"), "stopped")
        (ui.home / "allow-delta").touch()
        (ui.home / "allow-terminal").touch()
        self.assertEqual(ui.ready()["messages"][-1]["text"], "partial reply")

        (ui.home / "stop-timeout").unlink()
        (ui.home / "stop-error").touch()
        ui.thermal_sample(2, state="normal", temp=70, duration=0)
        ui.wait_for(lambda: (ui.thermal_view()["sample"] or {}).get("state") == "normal", "idle thermal recovery")
        ui.wait_for(lambda: ui.call("clickThermalStop", "true") == "true", "Stop in the Runtime drawer")
        ui.wait_for(lambda: "could not be verified" in ui.thermal_view()["error"], "idle Stop error")
        self.assertEqual(ui.ready()["runtime"].get("state"), "ready")
        (ui.home / "stop-error").unlink()
        self.assertEqual(ui.call("clickThermalStop", "true"), "true")
        ui.wait_state(lambda state: state["runtime"].get("state") == "stopped", "idle Stop success")
        self.assertFalse(ui.thermal_view()["visible"])

    def test_earlier_agent_keeps_chat_without_thermal_events(self):
        ui = self.ui
        ui.stop_shell()
        ui.stub_thermal_runtime()
        (ui.home / "thermal-unsupported").touch()
        (ui.home / "allow-delta").touch()
        (ui.home / "allow-terminal").touch()
        ui.session = ui.start_shell(secondary=True)
        ui.ready()
        ui.call("send", "legacy chat")
        self.assertEqual(ui.ready()["messages"][-1]["text"], "partial reply")
        self.assertNotIn("--thermal-events", json.loads((ui.home / "ask-args").read_text()))
        self.assertFalse(ui.thermal_view()["visible"])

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
