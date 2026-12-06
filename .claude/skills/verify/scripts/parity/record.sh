#!/bin/zsh
# record.sh <name> <seconds> <wallpaper.png> [launch flags...]
# Puts a wallpaper behind everything, launches the verify copy with direct exec (so the ripple can bend the screen), records the
# screen to /tmp/openlookaway-verify/evidence/<name>.mov, then cleans up. Seed reminders first with verify.sh seed.
# Tile frames with: nix shell nixpkgs#ffmpeg -c ffmpeg -ss 0 -t 2 -i <mov> -vf "fps=15,crop=W:H:X:Y,scale=480:-2,tile=5x6" -frames:v 1 out.png
# Place the wallpaper in a rect (top-left points) with BACKDROP_RECT="x y w h"; NODIRECT=1 tests the no-permission look.
set -e
here=${0:A:h}; name=$1; secs=$2; wall=$3; shift 3
S=$here/../verify.sh
out=/tmp/openlookaway-verify/evidence; mkdir -p $out $here/bin
for t in backdrop click move; do [ $here/bin/$t -nt $here/$t.swift ] || swiftc -O $here/$t.swift -o $here/bin/$t; done
$here/bin/backdrop $wall $((secs + 8)) ${=BACKDROP_RECT:-} &
sleep 0.3
D=1; [ -n "${NODIRECT:-}" ] && D=
VERIFY_DIRECT=$D $S launch dark General "$@" >/dev/null &
sleep 2.2
rm -f $out/$name.mov
screencapture -x -v -V $secs $out/$name.mov
$S cleanup >/dev/null
echo $out/$name.mov
