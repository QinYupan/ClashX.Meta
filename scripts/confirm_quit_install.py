import argparse
import json
import os
import signal
import subprocess
import time


APP_ID = "com.metacubex.ClashX.meta"


def quit_target(observation):
    data = observation.get("data") or {}
    if not observation.get("success"):
        return None
    if not {"退出ClashX?", "Quit ClashX?"}.intersection(data.get("textElements", [])):
        return None
    target = observation.get("target_identity") or {}
    if not target.get("pid") or not target.get("window_id"):
        return None
    for button in ["退出", "Quit"]:
        if button in data.get("buttons", []):
            return button, str(target["window_id"])
    return None


def watch(parent):
    attempted = set()
    while os.getppid() == parent:
        try:
            result = subprocess.run(
                ["peekaboo", "dialog", "list", "--app", APP_ID, "--json"],
                text=True, capture_output=True, timeout=3,
            )
            target = quit_target(json.loads(result.stdout))
            if target and target not in attempted:
                if os.getppid() != parent:
                    return
                attempted.add(target)
                button, window = target
                action = subprocess.run(
                    ["peekaboo", "dialog", "click", "--app", APP_ID,
                     "--window-id", window, "--button", button, "--json"],
                    text=True, capture_output=True, timeout=3,
                )
                if json.loads(action.stdout).get("success"):
                    print("已确认 ClashX 退出，继续安装事务。", flush=True)
        except (subprocess.TimeoutExpired, json.JSONDecodeError):
            pass
        time.sleep(0.1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("parent", type=int)
    arguments = parser.parse_args()
    os.setsid()

    def terminate(number, frame):
        signal.signal(number, signal.SIG_IGN)
        os.killpg(os.getpgrp(), number)
        raise SystemExit(128 + number)

    for item in [signal.SIGTERM, signal.SIGHUP, signal.SIGINT]:
        signal.signal(item, terminate)
    watch(arguments.parent)
