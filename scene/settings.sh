#!/bin/sh
# His settings file on the real screen: made on ⌘, , a new key, a wrong line. Puts the
# file back. It takes the screen for about 20 seconds. $1: folder with `drive` and `keyfree`.
set -eu
D=$1
F=$HOME/.config/looker/config
app=$(pgrep -x Looker)
show() { case "$("$D/drive" frame)" in hidden*) open -a "$HOME/Applications/Looker.app"; sleep 1 ;; esac; }
front() { osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.js'; }
keys() { echo "L: $("$D/keyfree" 37), T: $("$D/keyfree" 17)"; }
show; "$D/drive" key 43 cmd; sleep 2.5
echo "after ⌘,: front $(front), pane $("$D/drive" frame)"
KEEP=$(mktemp); cp "$F" "$KEEP"; trap 'cp "$KEEP" "$F"' EXIT
sed 's/^key = .*/key = hyper+t/' "$KEEP" >"$F"
show; "$D/drive" key 43 cmd,shift; sleep 0.7; echo "file says hyper+t | $(keys)"
{ cat "$KEEP"; echo 'colour = red'; } >"$F"
"$D/drive" key 43 cmd,shift; sleep 1
osascript -l JavaScript -e "const p = Application('System Events').processes.whose({unixId: $app})[0]; const w = p.windows().find(w => w.buttons().some(b => b.name() == 'Open Settings')); const t = w.staticTexts().map(t => t.value()).join(' | '); w.buttons.byName('OK').click(); t"
sleep 0.7; echo "after OK | $(keys) | pane $("$D/drive" frame)"
