#!/bin/zsh
# Exercise provider status over stdio using only synthetic, isolated profiles.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
fixture="$(mktemp -d "$PWD/.build/profile-check.XXXXXXXX")"
trap 'rm -f "$fixture"/{claude,codex,probe,main.swift}; rmdir "$fixture/data/codex-profile" "$fixture/data" "$fixture" 2>/dev/null || true' EXIT
cat > "$fixture/claude" <<'CLAUDE'
#!/bin/sh
test "$*" = "auth status --json" || exit 1
printf '%s\n' '{' '  "loggedIn": true,' '  "email": "one@example.invalid"' '}'
CLAUDE
cat > "$fixture/codex" <<'CODEX'
#!/usr/bin/env python3
import json, os, sys
assert sys.argv[1] == "app-server"
separate = os.environ["CODEX_HOME"].endswith("/data/codex-profile")
assert separate == ('cli_auth_credentials_store="keyring"' in sys.argv)
for line in sys.stdin:
    request = json.loads(line)
    if request["method"] == "initialized": continue
    if request["method"] == "initialize":
        result = {}
    else:
        assert request["method"] == "account/read"
        assert request["params"] == {"refreshToken": False}
        result = {"account": {"type": "chatgpt", "email": ("web" if separate else "cli") + "@example.invalid"}}
    print(json.dumps({"id": request["id"], "result": result}), flush=True)
CODEX
chmod 700 "$fixture/claude" "$fixture/codex"
cat > "$fixture/main.swift" <<'SWIFT'
import BaristaCore
precondition(AccountProfile.claude.inspect() == .signedIn("one@example.invalid"))
precondition(AccountProfile.codex.inspect() == .signedIn("cli@example.invalid"))
precondition(AccountProfile.chatGPT.inspect() == .signedIn("web@example.invalid"))
precondition(AccountProfile.chatGPTApp.inspect() == .unavailable)
print("PASS CLI and separate profile identity, multiline JSON, no refresh and desktop fallback")
SWIFT
swiftc -I .build/debug .build/debug/BaristaCore.o .build/debug/BaristaShared.o "$fixture/main.swift" -o "$fixture/probe"
env -i PATH="$fixture:/usr/bin:/bin" HOME="$fixture" CFFIXED_USER_HOME="$fixture" BARISTA_DATA_DIR="$fixture/data" CODEX_HOME="$fixture/cli" "$fixture/probe"
