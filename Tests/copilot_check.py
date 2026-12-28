"""Run the installed GitHub Copilot CLI against a local synthetic model and fake power service."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import time

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--bin-dir", type=Path, default=root / ".build/debug")
args = parser.parse_args()
cli = args.bin_dir.resolve() / "barista"
service = cli.with_name("BaristaChecks" if cli.with_name("BaristaChecks").exists() else "barista-app")
copilot = shutil.which("copilot")
assert copilot and cli.exists() and service.exists(), "Requires a local Copilot CLI and a debug build"
events = []
observed = []


class Model(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        tools = [t["function"]["name"] for t in data.get("tools", []) if "function" in t]
        status = next((t for t in tools if t.endswith("barista_status")), None)
        active = invoke("status")["state"]["sessions"]
        observed.append((bool(active), status, any(m["role"] == "tool" for m in data["messages"])))
        call = bool(status and not events)
        events.append(call)
        delta = {"role": "assistant", "content": "COMPLETE"}
        if call:
            delta = {"role": "assistant", "tool_calls": [{"index": 0, "id": "call_1", "type": "function",
                     "function": {"name": status, "arguments": "{}"}}]}
        body = {"id": "cmpl-local", "object": "chat.completion.chunk", "created": int(time.time()),
                "model": data.get("model"), "choices": [{"index": 0, "delta": delta, "finish_reason": None}]}
        if data.get("stream"):
            output = "data: " + json.dumps(body) + "\n\n"
            body["choices"] = [{"index": 0, "delta": {}, "finish_reason": "tool_calls" if call else "stop"}]
            output += "data: " + json.dumps(body) + "\n\ndata: [DONE]\n\n"
        else:
            body.update(object="chat.completion", choices=[{"index":0, "message":delta, "finish_reason":"tool_calls" if call else "stop"}])
            output = json.dumps(body)
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream" if data.get("stream") else "application/json")
        self.send_header("Content-Length", str(len(output.encode())))
        self.end_headers()
        self.wfile.write(output.encode())


with tempfile.TemporaryDirectory(prefix="brew-") as tmp, ThreadingHTTPServer(("127.0.0.1", 0), Model) as model:
    home = Path(tmp)
    folder = home / ".copilot"
    folder.mkdir()
    sock = str(home / "test.sock")
    env = dict(HOME=tmp, CFFIXED_USER_HOME=tmp, XDG_CONFIG_HOME=tmp, COPILOT_HOME=str(folder),
               PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", BARISTA_DATA_DIR=str(home/"state"),
               CLAUDE_CONFIG_DIR=str(home/".claude"), CODEX_HOME=str(home/".codex"),
               COPILOT_AUTO_UPDATE="false", COPILOT_OFFLINE="true", COPILOT_MODEL="gpt-4.1",
               COPILOT_PROVIDER_BASE_URL=f"http://127.0.0.1:{model.server_port}/v1")

    def run(*cmd, timeout=12):
        return subprocess.run(cmd, env=env, cwd=tmp, capture_output=True, text=True, timeout=timeout)

    def invoke(*cmd):
        return json.loads(run(cli, *cmd, "--socket", sock, "--no-launch", "--json").stdout)

    server = subprocess.Popen([service, "--serve", sock], env=env, cwd=tmp, stdout=subprocess.DEVNULL)
    try:
        for _ in range(100):
            if Path(sock).exists():
                break
            time.sleep(.05)
        assert not invoke("status")["state"]["awake"]
        hooks = folder / "hooks/barista.json"
        assert run(cli, "hooks", "install", "--agent", "copilot", "--settings", hooks).returncode == 0
        config = json.loads(hooks.read_text())
        for commands in config["hooks"].values():
            for hook in commands:
                hook["bash"] += " --socket " + sock + " --no-launch"
        hooks.write_text(json.dumps(config))
        registration = folder / "mcp-config.json"
        for action in ["install", "install", "status"]:
            assert run(cli, "mcp", action, "--agent", "copilot").stdout.strip() == "connected"
        mcp = json.loads(registration.read_text())
        target = mcp["mcpServers"]["barista"]
        assert target["args"] == ["mcp"] and Path(target["command"]).resolve() == cli.resolve()
        target["args"] += ["--socket", sock, "--no-launch"]
        registration.write_text(json.dumps(mcp))
        assert run(copilot,"mcp","get","barista").returncode == 0
        (home / "state/prompt-settings.json").write_text(json.dumps({"copilot":True}))
        threading.Thread(target=model.serve_forever,daemon=True).start()
        result = run(copilot,"--disable-builtin-mcps","--no-auto-update","--no-ask-user",
                     "--allow-tool=barista(barista_status)","-p","Check the local timer.",timeout=35)
        model.shutdown()
        assert "barista_status" in result.stdout and "COMPLETE" in result.stdout
        saved = home / "state/prompts.jsonl"
        captured = [json.loads(line) for line in saved.read_text().splitlines()]
        assert [(p["agent"],p["text"]) for p in captured] == [("copilot","Check the local timer.")]
        assert result.returncode == 0 and any(o[0] for o in observed), "Copilot did not acquire a session"
        assert any(o[1] for o in observed) and any(o[2] for o in observed), "Missing MCP exchange"
        assert not invoke("status")["state"]["awake"], "Copilot did not release the session"
        (home / "state/prompt-settings.json").write_text(json.dumps({"copilot":False}))
        events.clear()
        observed.clear()
        threading.Thread(target=model.serve_forever,daemon=True).start()
        result = run(copilot,"--disable-builtin-mcps","--no-auto-update","--no-ask-user",
                     "--allow-tool=barista(barista_status)","-p","Check another local timer.",timeout=35)
        model.shutdown()
        assert result.returncode == 0 and any(active and tool for active, tool, _ in observed)
        assert not invoke("status")["state"]["awake"]
        assert len(saved.read_text().splitlines()) == 1
        target["args"] = ["mcp"]
        registration.write_text(json.dumps(mcp))
        assert run(cli, "mcp", "uninstall", "--agent", "copilot").stdout.strip() == "missing"
        assert run(cli, "hooks", "uninstall", "--agent", "copilot", "--settings", hooks).returncode == 0
        print("PASS installed Copilot CLI, registration, lifecycle, prompt opt-out and MCP tool exchange")
    finally:
        server.terminate()
        server.wait(timeout=5)
