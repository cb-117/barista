"""Exercise both stdio implementations with a fake control service and isolated account data."""
import datetime
import json
import os
from pathlib import Path
import subprocess

NAMES = set("""status history acquire heartbeat extend release usage system limits spend projects days prompts
overview preflight capacity agents sessions forecast doctor capabilities compare anomalies recommendations activity""".split())


def environment(temporary):
    home = Path(temporary) / "mcp-home"
    home.mkdir(exist_ok=True)
    return {**os.environ, "HOME": str(home), "CFFIXED_USER_HOME": str(home), "USERPROFILE": str(home),
            "BARISTA_DATA_DIR": str(home / "data"), "CLAUDE_CONFIG_DIR": str(home / ".claude"),
            "CODEX_HOME": str(home / ".codex"), "COPILOT_HOME": str(home / ".copilot"), "GROK_HOME": str(home / ".grok")}


def contract(rpc, cli, endpoint, isolated):
    def tool(name, **args):
        reply = rpc("tool", "tools/call", {"name": "barista_" + name, "arguments": args})
        assert len(json.dumps(reply, ensure_ascii=False, separators=(",", ":")).encode()) <= 65536
        return reply["result"]

    def success(name, **args):
        response = tool(name, **args)
        assert not response["isError"], (name, response)
        return response["structuredContent"]

    def names():
        tools = rpc("tools", "tools/list")["result"]["tools"]
        assert all(t["inputSchema"]["additionalProperties"] is False for t in tools)
        assert len({t["name"] for t in tools}) == len(tools)
        return {t["name"].removeprefix("barista_") for t in tools}

    assert names() == NAMES - {"prompts"}, names()
    assert tool("prompts")["structuredContent"]["error"]["code"] == "permission_denied"
    for name in sorted(NAMES - {"prompts", "acquire", "heartbeat", "extend", "release"}):
        success(name)
    resources = rpc("list", "resources/list")["result"]["resources"]
    assert {"barista://overview", "barista://sessions", "barista://limits"} <= {r["uri"] for r in resources}
    for entry in resources:
        content = rpc("read", "resources/read", {"uri": entry["uri"]})["result"]["contents"][0]
        assert content["uri"] == entry["uri"] and isinstance(json.loads(content["text"]), dict)
    assert "error" in rpc("read", "resources/read", {"uri": "file:///etc/passwd"})
    assert tool("projects", limit=True)["isError"] and tool("projects", limit=1.1)["isError"]
    assert tool("days", days=91)["isError"] and tool("spend", period="year")["isError"]
    assert tool("projects", fields=["notAField"])["isError"]
    assert tool("preflight", agents=0)["isError"]
    assert tool("acquire", title="x" * 101)["isError"]
    assert success("compare")["baseline"]["id"] == "month"
    assert all(not row.get("owned") and not set(row).intersection({"id", "message", "title", "processIdentity"})
               for row in success("sessions")["sessions"])
    assert "stopToken" not in json.dumps(success("status"))
    assert success("usage")["generatedAt"] == success("usage")["generatedAt"]
    data = Path(isolated["BARISTA_DATA_DIR"])
    data.mkdir(parents=True, exist_ok=True)
    permissions = data / "mcp-permissions.json"
    permissions.write_text(json.dumps(dict(system=True, usage=True, prompts=True, sessionControl=True)))
    assert names() == NAMES
    date = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    (data / "prompts.jsonl").write_text("".join(json.dumps(dict(agent="cursor", date=date,
        text=f"synthetic-{i} " + "X" * 2000)) + "\n" for i in range(45)))
    for agent, folder, entry in [
        ("claude", ".claude/projects", {"type": "user", "message": {"content": "synthetic-claude"}}),
        ("codex", ".codex/sessions", {"type": "response_item", "payload": {
            "type": "message", "role": "user", "content": [{"type": "input_text", "text": "synthetic-codex"}]}}),
    ]:
        source = data.parent / folder
        source.mkdir(parents=True, exist_ok=True)
        lines = [dict(entry, timestamp=date), {"timestamp": date, "type": "assistant", "message": {"content": "ignore"}}]
        (source / "test.jsonl").write_text("".join(json.dumps(row, separators=(",", ":")) + "\n" for row in lines))
        assert [r["text"] for r in success("prompts", agent=agent)["prompts"]] == ["synthetic-" + agent]
        policy = data / "prompt-settings.json"
        policy.write_text(json.dumps({agent: False}))
        # Saving is off by default and separate from reading the agent's own log.
        assert [r["text"] for r in success("prompts", agent=agent)["prompts"]] == ["synthetic-" + agent]
        with (data / "prompts.jsonl").open("a") as handle:
            handle.write(json.dumps(dict(agent=agent, date=date, text="synthetic-" + agent)) + "\n")
        assert [r["text"] for r in success("prompts", agent=agent)["prompts"]] == ["synthetic-" + agent]
        policy.unlink()
        assert [r["text"] for r in success("prompts", agent=agent)["prompts"]] == ["synthetic-" + agent]
    page = success("prompts", search="synthetic-", fields=["text"], limit=2)
    assert len(page["prompts"]) == 2 and set(page["prompts"][0]) == {"text"}
    more = success("prompts", search="synthetic-", cursor=page["nextCursor"], limit=2)
    assert not ({r["text"] for r in page["prompts"]} & {r["text"] for r in more["prompts"]})
    assert success("prompts", limit=45)["nextCursor"]
    assert tool("prompts", cursor="-1")["isError"]

    lease = success("acquire", title="synthetic-private-title")["session"]["id"]
    success("extend", id=lease, seconds=10)
    # A different stdio client cannot acquire authority by knowing the ID.
    def separate(socket, calls):
        requests = [{"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {"protocolVersion": "2025-11-25"}}]
        requests.extend({"jsonrpc": "2.0", "id": i + 1, "method": "tools/call",
                         "params": {"name": "barista_" + name, "arguments": args}} for i, (name, args) in enumerate(calls))
        process = subprocess.run([str(cli), "mcp", "--socket", socket, "--no-launch"], env=isolated,
                                 input="".join(json.dumps(row) + "\n" for row in requests), text=True,
                                 capture_output=True, timeout=15, check=True)
        results = [json.loads(row)["result"] for row in process.stdout.splitlines()[1:]]
        assert len(results) == len(calls)
        return [r["structuredContent"]["error"]["code"] for r in results]

    assert separate(endpoint, [("heartbeat", {"id": lease}), ("extend", {"id": lease, "seconds": 10}),
                               ("release", {"id": lease})]) == ["not_owner"] * 3
    assert separate(endpoint + ".absent", [("usage", {}), ("prompts", {})]) == ["unavailable"] * 2
    success("heartbeat", id=lease)
    success("release", id=lease)
    success("release", id=lease)
    permissions.write_text(json.dumps(dict(system=False, usage=False, prompts=False, sessionControl=False)))
    for name, args in [("usage", {}), ("system", {}), ("prompts", {}), ("acquire", {"title": "denied"})]:
        assert tool(name, **args)["structuredContent"]["error"]["code"] == "permission_denied"
    assert "error" in rpc("denied", "resources/read", {"uri": "barista://limits"})
    permissions.write_text("{")
    assert tool("usage")["isError"]
    permissions.unlink()
    log = (data / "mcp-calls.jsonl").read_text()
    assert "barista_prompts" in log and "synthetic-" not in log and lease not in log
    print("PASS MCP: schema, permissions, resources, paging, budgets, privacy and isolated leases", flush=True)


def hooks(cli, endpoint, invoke, isolated):
    """Connected hooks capture only prompt events, independently of MCP permission."""
    data = Path(isolated["BARISTA_DATA_DIR"])
    saved = data / "prompts.jsonl"
    saved.unlink(missing_ok=True)
    switch = data / "prompt-settings.json"
    switch.unlink(missing_ok=True)
    agents = ("claude", "codex", "copilot", "grok")
    settings = data / "hooks" / "barista.json"
    settings.parent.mkdir(exist_ok=True)

    def command(agent, action):
        return subprocess.run([str(cli), "hooks", action, "--agent", agent, "--settings", str(settings)],
                              capture_output=True, text=True, env=isolated, timeout=10, check=True).stdout

    def event(agent, name):
        payload = dict(prompt="synthetic-input", cwd=str(data / "example"))
        extra = ["--event", name] if agent == "copilot" else []
        if agent == "copilot":
            payload["sessionId"] = "same-id"
        elif agent == "cursor":
            payload.update(conversation_id="same-id", generation_id="turn", workspace_roots=[payload["cwd"]], hook_event_name=name)
        else:
            payload.update(session_id="same-id", hook_event_name=name)
        result = subprocess.run([str(cli), "hook", "--agent", agent, *extra, "--socket", endpoint, "--no-launch"],
                                input=json.dumps(payload), capture_output=True, text=True, env=isolated, timeout=10, check=True)
        if agent == "cursor":
            assert json.loads(result.stdout) == ({"continue": True} if name == "beforeSubmitPrompt" else {})
        else:
            assert result.stdout == ""

    for agent in ("copilot", "grok"):
        command(agent, "install")
        command(agent, "install")
        assert command(agent, "status").startswith("Connected")
        entries = json.loads(settings.read_text())["hooks"]
        assert all(len(groups) == 1 for groups in entries.values())
        if agent == "copilot":
            key = "powershell" if os.name == "nt" else "bash"
            assert all(groups[0][key].endswith(" --event " + e) for e, groups in entries.items())
            assert "agentStop" in entries and "sessionEnd" in entries
        else:
            assert entries["PreToolUse"][0]["matcher"] == "*"
            assert "StopCancelled" in entries and "StopFailure" in entries
        command(agent, "uninstall")
        assert not settings.exists() or not json.loads(settings.read_text()).get("hooks")

    def active():
        return {s["title"] for s in invoke("status")["state"]["sessions"] if s["source"] == "agent"}

    event("copilot", "userPromptSubmitted")
    event("copilot", "agentStop")
    assert not saved.exists(), "prompts are saved only after you turn it on"
    for action in (["hooks", "install"], ["setup"], ["mcp", "install"]):
        refused = subprocess.run([str(cli), *action, "--agent", "cursor"], capture_output=True, text=True, env=isolated, timeout=10)
        assert refused.returncode != 0 and "Grok Build" in refused.stderr, refused
    switch.write_text(json.dumps({agent: True for agent in agents}))
    event("copilot", "userPromptSubmitted")
    event("grok", "UserPromptSubmit")
    assert {"GitHub Copilot · example", "Grok Build · example"} <= active()
    event("copilot", "postToolUse")
    event("grok", "StopCancelled")
    assert "GitHub Copilot · example" in active() and "Grok Build · example" not in active()
    event("copilot", "agentStop")
    assert "GitHub Copilot · example" not in active()
    def recorded():
        rows = [json.loads(line) for line in saved.read_text().splitlines()]
        assert all(r["project"] == "example" and r["text"] == "synthetic-input" for r in rows)
        return [r["agent"] for r in rows]

    assert recorded() == ["copilot", "grok"]
    events = {"copilot": ("userPromptSubmitted", "sessionEnd"), "grok": ("UserPromptSubmit", "StopFailure"),
              "claude": ("UserPromptSubmit", "SessionEnd"),
              "codex": ("UserPromptSubmit", "SessionEnd")}
    for agent, (start, end) in events.items():
        event(agent, start)
        event(agent, end)
    expected = ["copilot", "grok", *events]
    assert recorded() == expected
    if os.name != "nt":
        assert saved.stat().st_mode & 0o777 == 0o600
    for agent, (start, end) in events.items():
        switch.write_text(json.dumps({**{a: True for a in agents}, agent: False}))
        event(agent, start)
        event(agent, end)
        other = "codex" if agent == "claude" else "claude"
        event(other, "UserPromptSubmit")
        event(other, "SessionEnd")
        expected.append(other)
        assert recorded() == expected
    for invalid in ['{', '{"claude": 0}', '{"codex": "false"}']:
        switch.write_text(invalid)
        event("claude", "UserPromptSubmit")
        event("claude", "SessionEnd")
        assert recorded() == expected
    switch.unlink()
    print("PASS hooks: four agents, capture off by default, per-agent choice, Cursor refused, malformed policy and lifecycle", flush=True)
