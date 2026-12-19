#!/bin/bash
# Render programs in the installed interpreter. The tests use temporary settings and no physical writes.
set -euo pipefail
unset PYTHONOPTIMIZE
cd "$(dirname "$0")/.."
out="${BUILD_ROOT:-$HOME/Library/Developer/Xcode/DerivedData/SidePulseTuner-local}"
python="${SIDEPULSE_PYTHON:-$HOME/.local/share/sidepulse/venv/bin/python}"
if [[ ! -x "$python" ]]; then
    echo "Set SIDEPULSE_PYTHON to the Python interpreter from the SidePulse installation." >&2
    exit 1
fi
mkdir -p "$out"
swiftc -module-cache-path "$out/cache" Core/*.swift Scripts/Check.swift -o "$out/check"
"$out/check" --programs | "$python" Scripts/validate.py
"$out/check" --timers | "$python" Scripts/validate_timers.py
"$out/check" --service-fixture | "$python" Scripts/validate_service.py
"$python" Scripts/validate_sessions.py
