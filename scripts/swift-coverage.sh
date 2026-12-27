#!/bin/sh
# Runs the shell tests under coverage and fails below BUDGET % of the
# testable lines in macos/Sources/LiteNotchUI. Pass --no-test to reuse the last run.
set -eu
cd "$(dirname "$0")/.."
if [ "${1:-}" != "--no-test" ]; then
    swift test --package-path macos --enable-code-coverage
fi
json=$(swift test --package-path macos --show-codecov-path)
exec python3 -I - "$json" "$PWD/macos/Sources/LiteNotchUI/" <<'PY'
import json, sys

# Files that cannot run in a unit test; each needs what a test host lacks.
EXCLUDED = {
    "PreviewRenderer.swift": "README preview tooling, run only by LiteNotchSnapshot",
    "SnapshotRenderer.swift": "snapshot tooling, run only by LiteNotchSnapshot",
    "SampleRenderer.swift": "sample-sheet tooling, run only by scripts/sample-sheet.py",
    "NotchPanel.swift": "the real NSPanel above the menu bar: screens, event monitors",
    "SystemNotificationObserver.swift": "AXObserver on Notification Center, needs Accessibility",
    "EventKitSource.swift": "the real EventKit store, needs calendar permission",
    "ClipboardHotKey.swift": "a Carbon hot key, a real NSPanel and a posted ⌘V (needs Accessibility)",
    "TerminalWindow.swift": "osascript driving Terminal/iTerm2, needs Automation permission",
    "AppleNotesScript.swift": "osascript driving Notes, needs Automation permission",
    "LevelSystem.swift": "the real volume (CoreAudio) and brightness (DisplayServices); tests must not change them",
}

path, root = sys.argv[1], sys.argv[2]
files = []
for f in json.load(open(path))["data"][0]["files"]:
    name = f["filename"]
    if name.startswith(root) and name[len(root):] not in EXCLUDED:
        lines = f["summary"]["lines"]
        files.append((lines["covered"], lines["count"], name[len(root):]))
covered = sum(c for c, _, _ in files)
total = sum(n for _, n, _ in files)
for c, n, name in sorted(files, key=lambda x: x[0] - x[1])[:12]:
    print(f"{100 * c / n:6.1f} %  {n - c:5d} lines missed  {name}")
pct = 100 * covered / total
print(f"Swift line coverage: {pct:.1f} % ({covered}/{total} lines; excluded: "
      + ", ".join(sorted(EXCLUDED)) + ")")
BUDGET = 86  # raise as tests are added; never lower
if pct < BUDGET:
    sys.exit(f"below the {BUDGET} % budget")
PY
