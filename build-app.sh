#!/bin/sh
# Build Looker.app and install it to ~/Applications. The build before stays
# beside it as "Looker.app.previous"; renaming it back is the way back.
set -eu
cd "$(dirname "$0")"

# 8 GB: one build at a time, also across projects.
while pgrep -x 'swift-build|swift-test' >/dev/null; do
    echo "waiting for another build to finish"
    sleep 15
done

xcrun swift build -c release

APP="$HOME/Applications/Looker.app"
NEW=.build/Looker.app
rm -rf "$NEW"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
cp .build/release/Looker "$NEW/Contents/MacOS/"
cp Info.plist "$NEW/Contents/"
cp Resources/AppIcon.icns "$NEW/Contents/Resources/"
# Always the same certificate, or macOS forgets the app's permissions at every build.
# Without one, sign for this Mac only.
ID="OmniWM Extension Self-Signed"
security find-identity -v -p codesigning | grep -qF "$ID" || ID=-
codesign --force -s "$ID" "$NEW"

mkdir -p "$HOME/Applications"
if [ -d "$APP" ]; then
    rm -rf "$APP.previous"
    mv "$APP" "$APP.previous"
fi
mv "$NEW" "$APP"
echo "Installed $APP"
