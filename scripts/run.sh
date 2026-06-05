#!/bin/bash
# Build and (re)launch Islet via launchd.
#
# Why launchd: the bare SPM binary must be its own TCC "responsible process".
# Launched from a shell, Calendar/Camera requests get attributed to the shell's
# host app and tccd silently DENIES instead of prompting. `launchctl submit`
# makes launchd the parent, so Islet owns its permission prompts.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build

launchctl remove com.islet.poc 2>/dev/null || true
pkill -x Islet 2>/dev/null || true
sleep 0.3

launchctl submit -l com.islet.poc -- "$PWD/.build/debug/Islet"
echo "Islet running — stop with: launchctl remove com.islet.poc"
