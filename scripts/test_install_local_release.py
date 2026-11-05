import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time
import zipfile
from unittest.mock import Mock, patch

from confirm_quit_install import quit_target, watch


MOCK = """#!/usr/bin/env python3
import json, os, pathlib, subprocess, sys
name = pathlib.Path(sys.argv[0]).name
state_path = pathlib.Path(os.environ["INSTALL_TEST_STATE"])
state = json.loads(state_path.read_text())
fault = os.environ.get("INSTALL_TEST_FAULT", "")
args = sys.argv[1:]
state["calls"].append(name)
code = 0
if name == "osascript":
    state["quits"] += 1
    if fault == "quit-fails" or fault == "rollback-quit-fails" and state["quits"] > 1:
        code = 1
    else:
        state["running"] = False
elif name == "pgrep":
    code = 0 if state["running"] else 1
elif name == "open":
    marker = (pathlib.Path(args[0]) / "marker").read_text()
    if fault == "reopen-fails" and marker == "old":
        code = 1
    else:
        state["running"] = True
        state["active"] = marker
elif name == "curl":
    version = "v1.19.33" if fault not in ["startup-fails", "rollback-quit-fails", "park-fails", "restore-fails", "reopen-fails", "interrupt"] else "v1.19.28"
    print(json.dumps({"version": version}))
elif name == "mv":
    if fault == "promote-fails" and ".clashx-meta-install." in args[0] and args[0].endswith("ClashX Meta.app"):
        code = 1
    elif fault == "park-fails" and args[1].endswith("/failed.app"):
        code = 1
    elif fault == "restore-fails" and ".backup-" in args[0]:
        code = 1
    else:
        code = subprocess.run(["/bin/mv", *args]).returncode
state_path.write_text(json.dumps(state))
sys.exit(code)
"""


def run_case(fault="", check_only=False, invalid_version=False, initially_running=True):
    source = Path(__file__).with_name("install-local-release.sh").read_text()
    with tempfile.TemporaryDirectory(prefix="clashx-install-test-") as temporary:
        root = Path(temporary)
        applications = root / "Applications"
        applications.mkdir()
        target = applications / "ClashX Meta.app"
        target.mkdir()
        (target / "marker").write_text("old")
        state_path = root / "state.json"
        state_path.write_text(json.dumps({"running": initially_running, "active": "old", "quits": 0, "calls": []}))
        commands = root / "bin"
        commands.mkdir()
        mock = commands / "mock"
        mock.write_text(MOCK)
        mock.chmod(0o755)
        for name in ["codesign", "osascript", "pgrep", "open", "defaults", "curl", "sleep", "mv"]:
            (commands / name).symlink_to(mock)
        installer = root / "install.sh"
        installer.write_text(source.replace("/Applications/", f"{applications}/"))
        archive = root / "app.zip"
        with zipfile.ZipFile(archive, "w") as package:
            package.writestr("ClashX Meta.app/marker", "new")
            package.writestr(
                "ClashX Meta.app/Contents/Info.plist",
                plistlib.dumps({
                    "CFBundleShortVersionString": "v1.0" if invalid_version else "v1.4.47",
                    "CFBundleVersion": "803",
                    "coreVersion": "v1.19.33",
                }),
            )
        environment = {
            **os.environ,
            "PATH": f"{commands}:{os.environ['PATH']}",
            "TMPDIR": str(root),
            "INSTALL_TEST_STATE": str(state_path),
            "INSTALL_TEST_FAULT": fault,
        }
        arguments = ["bash", str(installer)]
        if check_only:
            arguments.append("--check")
        if fault == "interrupt":
            process = subprocess.Popen(
                [*arguments, str(archive)], env=environment, text=True,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            )
            try:
                deadline = time.monotonic() + 10
                while True:
                    try:
                        active = json.loads(state_path.read_text())["active"]
                    except json.JSONDecodeError:
                        active = None
                    if active == "new":
                        break
                    assert process.poll() is None and time.monotonic() < deadline
                    time.sleep(0.01)
                process.terminate()
                output, _ = process.communicate(timeout=20)
                assert process.returncode == 143, output
                result = Mock(returncode=process.returncode, stdout=output)
            finally:
                if process.poll() is None:
                    process.terminate()
                    process.wait(timeout=20)
        else:
            result = subprocess.run(
                [*arguments, str(archive)], env=environment, text=True,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=20,
            )
        state = json.loads(state_path.read_text())
        backups = list(applications.glob("ClashX Meta.app.backup-*"))
        expected_failure = bool(fault or invalid_version)
        assert (result.returncode != 0) == expected_failure, result.stdout
        if fault in ["rollback-quit-fails", "park-fails"]:
            assert (target / "marker").read_text() == "new"
            assert len(backups) == 1 and (backups[0] / "marker").read_text() == "old"
            assert "自动恢复中止" in result.stdout if fault == "rollback-quit-fails" else "无法移走失败应用" in result.stdout
        elif fault == "restore-fails":
            assert not target.exists()
            assert len(backups) == 1 and (backups[0] / "marker").read_text() == "old"
            assert "无法恢复原应用" in result.stdout
        elif fault == "reopen-fails":
            assert (target / "marker").read_text() == "old"
            assert not backups and not state["running"]
            assert "原应用文件已恢复，但启动失败" in result.stdout
        elif expected_failure or check_only:
            assert (target / "marker").read_text() == "old", result.stdout
            assert not backups, result.stdout
            assert state["running"] and state["active"] == "old", result.stdout
        else:
            assert (target / "marker").read_text() == "new"
            assert len(backups) == 1 and (backups[0] / "marker").read_text() == "old"
            assert state["running"] and state["active"] == "new"
            assert "安装完成" in result.stdout, result.stdout
        if check_only or invalid_version:
            assert not any(name in state["calls"] for name in ["osascript", "open", "mv", "defaults"])
        if not initially_running:
            assert state["quits"] == 0, result.stdout
        if fault in ["rollback-quit-fails", "park-fails", "restore-fails", "reopen-fails"]:
            assert list(applications.glob(".clashx-meta-install.*"))
        print(f"PASS {fault or ('invalid-version' if invalid_version else 'check-only' if check_only else 'install' if initially_running else 'install-stopped')}")


def test_quit_confirmation():
    dialog = {
        "success": True,
        "data": {"textElements": ["退出ClashX?"], "buttons": ["取消", "退出"]},
        "target_identity": {"pid": 123, "window_id": 456},
    }
    assert quit_target(dialog) == ("退出", "456")
    unrelated = {**dialog, "data": {"textElements": ["删除配置？"], "buttons": ["退出"]}}
    assert quit_target(unrelated) is None
    assert quit_target({**dialog, "target_identity": {}}) is None
    for observation, clicks in [(dialog, 1), (unrelated, 0)]:
        commands = []

        def run(arguments, **kwargs):
            commands.append(arguments)
            payload = observation if "list" in arguments else {"success": True}
            return Mock(stdout=json.dumps(payload))

        parents = [123, 123, 1] if clicks else [123, 1]
        with patch("confirm_quit_install.os.getppid", side_effect=parents), \
                patch("confirm_quit_install.subprocess.run", side_effect=run), \
                patch("confirm_quit_install.time.sleep"):
            watch(123)
            assert sum("click" in command for command in commands) == clicks
    with patch("confirm_quit_install.os.getppid", side_effect=[123, 1]), \
            patch("confirm_quit_install.subprocess.run", return_value=Mock(stdout=json.dumps(dialog))) as run:
        watch(123)
        assert run.call_count == 1
    print("PASS quit confirmation, dialog isolation, and parent-exit cleanup")


def test_confirmation_interrupt():
    with tempfile.TemporaryDirectory(prefix="clashx-quit-helper-test-") as temporary:
        root = Path(temporary)
        command = root / "peekaboo"
        pid_file = root / "peekaboo.pid"
        command.write_text('#!/bin/bash\necho $$ > "$QUIT_TEST_PID"\nexec sleep 30\n')
        command.chmod(0o755)
        environment = {**os.environ, "PATH": f"{root}:{os.environ['PATH']}", "QUIT_TEST_PID": str(pid_file)}
        helper = subprocess.Popen(
            [sys.executable, str(Path(__file__).with_name("confirm_quit_install.py")), str(os.getpid())],
            env=environment,
        )
        try:
            deadline = time.monotonic() + 5
            while not pid_file.exists():
                assert helper.poll() is None and time.monotonic() < deadline
                time.sleep(0.01)
            helper.terminate()
            assert helper.wait(timeout=5) == 143
            try:
                os.kill(int(pid_file.read_text()), 0)
            except ProcessLookupError:
                pass
            else:
                raise AssertionError("Quit helper left its UI subprocess running")
        finally:
            if helper.poll() is None:
                helper.terminate()
                helper.wait(timeout=5)
    print("PASS quit helper SIGTERM terminates and reaps its UI subprocess")


if __name__ == "__main__":
    test_quit_confirmation()
    test_confirmation_interrupt()
    run_case(fault="interrupt")
    run_case(check_only=True)
    run_case(invalid_version=True)
    run_case()
    run_case(initially_running=False)
    for fault in ["quit-fails", "promote-fails", "startup-fails", "rollback-quit-fails", "park-fails", "restore-fails", "reopen-fails"]:
        run_case(fault=fault)
