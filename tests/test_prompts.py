"""Prompt helpers must answer themselves under HAKUSPACE_ASSUME_YES."""

import subprocess

SNIPPET = """
source "$HAKU_DIR/scripts/functions.sh"
ask_yes_no "Proceed?" && echo "ANSWER=yes" || echo "ANSWER=no"
if IFS= read -r leftover; then echo "LEFTOVER=$leftover"; else echo "LEFTOVER=<none>"; fi
"""

PROMPT_SNIPPET = """
source "$HAKU_DIR/scripts/functions.sh"
ui_prompt "Choose [1-2]: " choice
echo "CHOICE=${choice:-EMPTY}"
if IFS= read -r leftover; then echo "LEFTOVER=$leftover"; else echo "LEFTOVER=<none>"; fi
"""


def _run(sandbox, snippet: str, stdin: bytes, **extra: str) -> str:
    env = {"HAKU_DIR": str(sandbox), "PATH": "/usr/bin:/bin", "HOME": str(sandbox)}
    env.update(extra)
    result = subprocess.run(
        ["bash", "-c", snippet], input=stdin, capture_output=True, env=env, timeout=30
    )
    return (result.stdout + result.stderr).decode(errors="replace")


def test_ask_yes_no_auto_answers_without_reading_stdin(sandbox):
    output = _run(sandbox, SNIPPET, b"n\n", HAKUSPACE_ASSUME_YES="1")
    assert "ANSWER=yes" in output
    assert "yes (auto)" in output
    # The queued "n" is still there: nothing consumed stdin.
    assert "LEFTOVER=n" in output


def test_ui_prompt_auto_leaves_default_in_place(sandbox):
    output = _run(sandbox, PROMPT_SNIPPET, b"7\n", HAKUSPACE_ASSUME_YES="1")
    assert "CHOICE=EMPTY" in output
    assert "(auto: default)" in output
    assert "LEFTOVER=7" in output


def test_interactive_prompts_still_read_stdin(sandbox):
    yes = _run(sandbox, SNIPPET, b"y\n")
    assert "ANSWER=yes" in yes
    assert "LEFTOVER=<none>" in yes

    no = _run(sandbox, SNIPPET, b"n\n")
    assert "ANSWER=no" in no

    chosen = _run(sandbox, PROMPT_SNIPPET, b"2\n")
    assert "CHOICE=2" in chosen
