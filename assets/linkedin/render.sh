#!/bin/sh
# Draws the LinkedIn images and the link preview (docs/images/social.png) from cards.html. Needs Google Chrome.
set -e
cd "$(dirname "$0")"
shot() { # card, width, height, scale, output
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --user-data-dir="$tmp" --hide-scrollbars \
    --allow-file-access-from-files --force-device-scale-factor="$4" --window-size="$2,$3" --virtual-time-budget=3000 \
    --screenshot="$5" "file://$PWD/cards.html#$1" 2>/dev/null
}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
shot cover 1200 627 2 "$PWD/../../docs/images/social.png"
for n in 1 2 3 4; do shot $n 1080 1350 1 "$PWD/architect-$n.png"; done
