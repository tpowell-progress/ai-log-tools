#!/usr/bin/env bash
# Install buildkite-logs MCP server + bk-diagnose skill into ~/.copilot
#
# Usage: ./install.sh [--server-dir DIR] [--remove]
#
# Environment variables:
#   SERVER_DIR  - Override server directory (default: script directory)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MCP_CONFIG="$HOME/.copilot/mcp-config.json"
SKILLS_DIR="$HOME/.copilot/skills"
SERVER_DIR="${SERVER_DIR:-$SCRIPT_DIR}"
MODE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --server-dir) SERVER_DIR="$2"; shift 2 ;;
        --remove)     MODE="--remove";  shift   ;;
        *) echo "Usage: $0 [--server-dir DIR] [--remove]"; exit 1 ;;
    esac
done

SERVER_DIR="$(cd "$SERVER_DIR" && pwd)"

if [[ "$MODE" != "--remove" && ! -f "$SERVER_DIR/buildkite_logs_server.py" ]]; then
    echo "Error: buildkite_logs_server.py not found in $SERVER_DIR"
    exit 1
fi

# MCP server: use venv python if present, else python3
PYTHON="$SERVER_DIR/.venv/bin/python"
[[ -x "$PYTHON" ]] || PYTHON="python3"

# --- bk-diagnose skill ---
if [[ "$MODE" == "--remove" ]]; then
    rm -rf "$SKILLS_DIR/bk-diagnose"
    echo "✓ Removed bk-diagnose skill"
else
    mkdir -p "$SKILLS_DIR/bk-diagnose"
    cp "$SCRIPT_DIR/skills/bk-diagnose/SKILL.md" "$SKILLS_DIR/bk-diagnose/SKILL.md"
    echo "✓ Installed bk-diagnose skill → $SKILLS_DIR/bk-diagnose/SKILL.md"
fi

# --- buildkite-logs MCP server ---
mkdir -p "$(dirname "$MCP_CONFIG")"
[[ -f "$MCP_CONFIG" ]] || echo '{"mcpServers":{}}' > "$MCP_CONFIG"

"$PYTHON" - <<PYEOF
import json, sys

path = "$MCP_CONFIG"
mode = "$MODE"
server_py = "$SERVER_DIR/buildkite_logs_server.py"
python_bin = "$PYTHON"

with open(path) as f:
    cfg = json.load(f)
cfg.setdefault("mcpServers", {})

if mode == "--remove":
    cfg["mcpServers"].pop("buildkite-logs", None)
    print("✓ Removed buildkite-logs from", path)
else:
    cfg["mcpServers"]["buildkite-logs"] = {
        "command": python_bin,
        "args": [server_py],
        "env": {},
    }
    print("✓ Added buildkite-logs →", path)

with open(path, "w") as f:
    json.dump(cfg, f, indent=2)
PYEOF
