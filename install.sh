#!/bin/zsh
set -eu
cd "${0:A:h}"
./build.sh
app="$HOME/Applications/Pocket Framing.app"
agent="$HOME/Library/LaunchAgents/local.pocket-framing.plist"
domain="gui/$(id -u)"
job="$domain/local.pocket-framing"
mkdir -p "$HOME/Applications" "${agent:h}"
if launchctl print "$job" >/dev/null 2>&1; then
  launchctl bootout "$job"
fi
ditto 'build/Pocket Framing.app' "$app"
codesign --verify --strict "$app"
/usr/libexec/PlistBuddy -c 'Clear dict' \
  -c 'Add :Label string local.pocket-framing' \
  -c 'Add :ProgramArguments array' \
  -c "Add :ProgramArguments:0 string $app/Contents/MacOS/PocketFraming" \
  -c 'Add :ProgramArguments:1 string --background' \
  -c 'Add :RunAtLoad bool true' \
  -c 'Add :KeepAlive dict' \
  -c 'Add :KeepAlive:SuccessfulExit bool false' \
  -c 'Add :LimitLoadToSessionType string Aqua' \
  -c Save "$agent"
chmod 644 "$agent"
plutil -lint "$agent"
launchctl bootstrap "$domain" "$agent"
