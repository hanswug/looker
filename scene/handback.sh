#!/bin/sh
# Opened from Finder the app really comes to the front. Does hiding give the keyboard
# back, and does it still open and close by its key afterwards? (10 s on your screen)
#   handback.sh <app name> <Quick Term's focuswatch> <a program that presses its key>
set -eu
APP=$1; LOG=$(mktemp)
"$2" >"$LOG" 2>&1 & W=$!; trap 'kill $W; rm "$LOG"' EXIT; shift 2; sleep 1
front() { osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.js'; }
holds() { sleep 0.2; grep ' focused-app: ' "$LOG" | tail -1 | sed 's/.*focused-app: //; s/(.*//'; }
echo "before: front $(front), keyboard $(holds)"
env -i /usr/bin/open -a "$HOME/Applications/$APP.app"; sleep 1
echo "opened: front $(front), keyboard $(holds)"
"$@"; sleep 0.8
echo "hidden: front $(front), keyboard $(holds)"
"$@"; sleep 0.8
echo "by key: front $(front), keyboard $(holds)"
"$@"; sleep 0.8
echo "hidden: front $(front), keyboard $(holds)"
