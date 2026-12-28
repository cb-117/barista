#!/usr/bin/env python3
"""Opens a packaged Barista.app on its usage pages, with invented logs in its own home, and fails if it quits.

Release builds use an older Swift than most Macs, so this catches crashes only the packaged app has.
Usage: python3 Tests/app_smoke.py [build/Barista.app]
"""
import datetime
import json
import os
import subprocess
import sys
import tempfile
import time

SECONDS = 12


def write_logs(home):
    now = datetime.datetime.now(datetime.timezone.utc)
    for number in range(4):
        cwd = f"{home}/work/project-{number}"
        folder = f"{home}/.claude/projects/project-{number}"
        os.makedirs(cwd)
        os.makedirs(folder)
        with open(f"{folder}/session-{number}.jsonl", "w") as log:
            for turn in range(6):
                stamp = (now - datetime.timedelta(minutes=20 * turn + number)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
                # The first project's activity has no folder, as real logs sometimes do.
                shared = {"timestamp": stamp, "sessionId": f"session-{number}", "cwd": cwd if number else None}
                log.write(json.dumps({**shared, "type": "user", "uuid": f"u{number}-{turn}",
                                      "message": {"role": "user", "content": "Invented prompt"}}) + "\n")
                log.write(json.dumps({**shared, "type": "assistant", "uuid": f"a{number}-{turn}", "requestId": f"r{number}-{turn}",
                                      "message": {"id": f"m{number}-{turn}", "role": "assistant", "content": [], "model": "claude-opus-5-5",
                                                  "usage": {"input_tokens": 100, "output_tokens": 50}}}) + "\n")


def start(app, home, tab):
    write_logs(home)
    os.makedirs(home + "/data")
    env = dict(os.environ, HOME=home, CFFIXED_USER_HOME=home, BARISTA_DATA_DIR=home + "/data", BARISTA_PING_URL="http://127.0.0.1:9/",
               BARISTA_CLAUDE_CREDENTIALS=home + "/none", BARISTA_CODEX_AUTH=home + "/none",
               CLAUDE_CONFIG_DIR=home + "/.claude", CODEX_HOME=home + "/.codex")
    return subprocess.Popen([app + "/Contents/MacOS/Barista", "--background", "--usage", tab], env=env,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def main():
    app = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "build/Barista.app")
    with tempfile.TemporaryDirectory() as folder:
        running = {}
        for tab in ("overview", "projects", "history"):
            os.makedirs(f"{folder}/{tab}")
            running[tab] = start(app, os.path.realpath(f"{folder}/{tab}"), tab)
        time.sleep(SECONDS)
        failed = [f"{tab} (exit {process.poll()})" for tab, process in running.items() if process.poll() is not None]
        for process in running.values():
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=10)
    if failed:
        sys.exit("FAIL packaged app quit on: " + ", ".join(failed))
    print("PASS packaged app stays open on Usage, Projects and History")


if __name__ == "__main__":
    main()
