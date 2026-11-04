#!/bin/sh
# Installs symphonyd as a LaunchAgent for the current user: starts at login, restarts if it exits.
set -eu
cd "$(dirname "$0")/.."
LABEL=ca.arraymusic.symphonyd
DEST="$HOME/Library/Application Support/Anti-Symphony"
BIN="$DEST/symphonyd"
LOG="$HOME/Library/Logs/symphonyd.log"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

make -s build/symphonyd build/symctl
mkdir -p "$DEST" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
cp build/symphonyd build/symctl "$DEST/"
sed -e "s|__BIN__|$BIN|" -e "s|__LOG__|$LOG|g" symphonyd/$LABEL.plist > "$PLIST"
# bootout returns before the old service has fully stopped; bootstrap fails until it has.
started=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
    if launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null; then started=1; break; fi
    sleep 0.5
done
[ "$started" = 1 ] || { echo "symphonyd didn't start (launchctl bootstrap failed)" >&2; exit 1; }
if [ -d "build/Symphony Control.app" ]; then
    rm -rf "/Applications/Symphony Control.app" "$HOME/Applications/Symphony Control.app"   # older installs used ~/Applications
    cp -R "build/Symphony Control.app" /Applications/
    echo "app:       /Applications/Symphony Control.app"
fi
echo "installed: $BIN"
echo "log:       $LOG"
