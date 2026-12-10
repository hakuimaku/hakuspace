"""install.sh behaviour in a throwaway HOME with stubbed write steps."""

from conftest import tree


def _out(result) -> str:
    return (result.stdout + result.stderr).decode(errors="replace")


def test_help_exits_zero(run_install):
    result = run_install("--help")
    assert result.returncode == 0
    assert "--no-wallpapers" in _out(result)


def test_unknown_flag_bails_before_side_effects(run_install, sandbox, home, calls):
    result = run_install("--bogus")
    assert result.returncode == 2
    assert "Unknown option" in _out(result)
    assert calls() == ""
    assert not (sandbox / "log").exists()
    assert tree(home) == set()


def test_invalid_wm_exits_before_dependencies(run_install, sandbox, home, calls):
    result = run_install("--wm", "bogus")
    assert result.returncode == 2
    assert "Invalid --wm" in _out(result)
    assert calls() == ""  # dependencies.sh never ran
    assert not (sandbox / "log").exists()
    assert tree(home) == set()


def test_invalid_mode_exits_before_side_effects(run_install, sandbox, home, calls):
    result = run_install("--mode", "hardlink")
    assert result.returncode == 2
    assert "Invalid --mode" in _out(result)
    assert calls() == ""
    assert not (sandbox / "log").exists()
    assert tree(home) == set()


def test_dry_run_prints_package_plan_and_writes_nothing(run_install, sandbox, home, calls):
    before = tree(home)
    result = run_install("--dry-run")
    output = _out(result)
    assert result.returncode == 0
    # Real packages.sh --plan output, not just a "[dry-run] packages.sh --plan" line.
    assert "PACKAGE INSTALLATION PLAN" in output
    assert "Package groups:" in output
    assert "[dry-run]" in output
    assert tree(home) == before
    assert calls() == ""
    assert not (sandbox / "log").exists()


def test_dry_run_never_prompts(run_install):
    result = run_install("--dry-run")
    output = _out(result)
    assert "Choose deployment mode" not in output
    assert "Choose Window Manager" not in output
    assert "Preview default: all window managers" in output
    assert "Preview default: symlink mode" in output


def test_yes_propagates_to_child_scripts(run_install, home, tmp_path):
    # No --mode on purpose: the real deploy_mode.sh must answer itself.
    result = run_install("-y", "--wm", "niri")
    output = _out(result)
    assert result.returncode == 0
    assert "(auto: default)" in output
    assert "Choose deployment mode [1-2] (default: 1): (auto: default)" in output

    seen = (tmp_path / "env.log").read_text()
    assert "ASSUME_YES=1" in seen
    assert "DEPLOY_MODE=symlink" in seen


def test_rerun_piped_never_opens_the_deck(run_install, sandbox, tmp_path, calls):
    # No arguments at all: this is the case that used to relaunch the TUI when
    # the log recorder re-executed install.sh inside a PTY.
    deps = sandbox / "scripts"
    (deps / "select_wm.sh").write_text("#!/usr/bin/env bash\necho niri\n")
    (deps / "select_wm.sh").chmod(0o755)
    (deps / "deploy_mode.sh").write_text("#!/usr/bin/env bash\necho symlink\n")
    (deps / "deploy_mode.sh").chmod(0o755)

    result = run_install(extra_env={"HAKUSPACE_ASSUME_YES": "1"})
    output = _out(result)
    assert result.returncode == 0, output
    assert not (tmp_path / "tui.marker").exists()
    # The re-exec went through the log recorder, and it stayed non-interactive.
    assert (sandbox / "log").is_dir()
    assert "STDIN_TTY=0" in (tmp_path / "env.log").read_text()
    assert "dependencies.sh|" in calls()


def test_dependency_failure_reports_context_and_exit_code(run_install, tmp_path):
    (tmp_path / "fail.conf").write_text("dependencies.sh 37\n")
    result = run_install("-y", "--wm", "niri", "--mode", "copy")
    output = _out(result)
    assert result.returncode == 37
    assert "Installation stopped" in output
    assert "dependencies.sh" in output
    assert "Log:" in output
    assert "Backup:" in output
    assert "Revert with:" in output


def test_doctor_failure_prints_summary_then_exits_with_doctors_code(run_install, tmp_path):
    (tmp_path / "fail.conf").write_text("doctor.sh 3\n")
    result = run_install("-y", "--wm", "niri", "--mode", "copy")
    output = _out(result)
    assert result.returncode == 3
    assert "All done!" in output
    assert "Diagnostics finished with issues (exit 3)" in output
    assert output.index("All done!") < output.index("Diagnostics finished with issues")


def test_no_wallpapers_skips_assets_but_keeps_visuals(run_install, calls):
    result = run_install("-y", "--wm", "niri", "--mode", "copy", "--no-wallpapers")
    output = _out(result)
    assert result.returncode == 0
    assert "Skipping wallpapers (--no-wallpapers)." in output
    assert "setup.sh|setup" in calls()
    assert "assets.sh|" not in calls()


def test_wallpapers_run_by_default(run_install, calls):
    result = run_install("-y", "--wm", "niri", "--mode", "copy")
    assert result.returncode == 0
    assert "assets.sh|" in calls()
