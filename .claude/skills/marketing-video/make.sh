#!/bin/sh
# make.sh <work dir> layers | card | still <seconds...> | video <out.mp4> | web <video.mp4>
# The work dir holds everything generated; the repository is only written by `web` and `card`.
set -eu
here=$(cd "$(dirname "$0")" && pwd); repo=$(cd "$here/../../.." && pwd)
mkdir -p "$1"; work=$(cd "$1" && pwd); cmd=$2; shift 2
mkdir -p "$work/ui" "$work/st"
cp "$here"/film.js "$here"/run.mjs "$here"/index.html "$here"/audio.py "$here"/sheet.py "$here"/art.png "$here"/package.json "$work/"
cp "$repo/macos/Icon/AppIcon.png" "$work/icon.png"
: "${CHROME:=$(ls -d "$HOME"/Library/Caches/ms-playwright/chromium-*/chrome-mac*/*.app/Contents/MacOS/* 2>/dev/null | tail -1)}"
: "${CHROME:=/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
export CHROME
cd "$work"
[ -d node_modules/three ] || npm install --silent --no-audit --no-fund
case $cmd in
layers) # the app's own views as 4x PNGs, built from HEAD in a throwaway worktree
    src="$work/src"; trap 'git -C "$repo" worktree remove --force "$src"' EXIT
    git -C "$repo" worktree add -q --detach "$src" HEAD
    git -C "$src" apply "$here/app.patch"
    node run.mjs wallbar # the film's wallpaper, which the glass captures sit on
    cp "$here/VideoAssets.swift" "$here/CardShots.swift" "$src/macos/Sources/LiteNotchUI/"
    SDKROOT=${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}; export SDKROOT
    cargo build -q --release -p litenotch-app --manifest-path "$src/Cargo.toml"
    swift build -c release --package-path "$src/macos" --product LiteNotchSnapshot
    cp "$(swift build -c release --package-path "$src/macos" --show-bin-path)/LiteNotchSnapshot" "$work/snapshot" # `card` uses it too
    rm -rf "$work/ui"; mkdir "$work/ui"
    VIDEO_WALL="$work/wallbar.png" "$work/snapshot" --video \
        "$src/macos/Fixtures" "$work/ui" "$work/art.png" -AppleLocale en_GB -AppleLanguages '(en-GB)'
    echo "$(ls ui | wc -l) layers in $work/ui" ;;
card) # assets/social-preview.png, the card GitHub shows for a shared link
    cp /System/Library/Fonts/SFNSMono.ttf "$work/"
    node run.mjs wall
    CARD_WALL="$work/wall.png" "$work/snapshot" --video "$repo/macos/Fixtures" "$work/ui" "$work/art.png" \
        -AppleLocale en_GB -AppleLanguages '(en-GB)'
    node run.mjs card
    mkdir -p "$repo/assets"
    ffmpeg -loglevel error -y -i card.png -vf scale=1280:640:flags=lanczos,format=rgb24 -frames:v 1 small.png
    [ "$(wc -c < small.png)" -lt 1000000 ] || { echo "over GitHub's 1 MB"; exit 1; }
    cp small.png "$repo/assets/social-preview.png"
    file "$repo/assets/social-preview.png"; wc -c < small.png ;;
still) rm -f st/*; node run.mjs still "$@"; uv run -q --with pillow python sheet.py; echo "$work/sheet.jpg" ;;
video)
    v=$(sed -n "s/^const VERSION='\(.*\)';/\1/p" film.js)
    grep -q "^version = \"$v\"" "$repo/Cargo.toml" || { echo "film.js says $v, Cargo.toml does not"; exit 1; }
    [ ! -e "$1" ] || { echo "$1 exists; choose another name"; exit 1; }
    uv run -q --with numpy --with scipy python audio.py &
    node run.mjs video 0 5310 4; wait $! # 88.5 s
    printf "file seg%s.mp4\n" 0 1 2 3 > list.txt
    ffmpeg -loglevel error -f concat -safe 0 -i list.txt -i mix.wav -map 0:v -map 1:a -c:v copy \
        -af loudnorm=I=-14:TP=-1.5:LRA=9 -ar 48000 -c:a aac -b:a 256k -movflags +faststart -shortest "$1"
    rm -f seg?.mp4
    ffprobe -v error -show_entries stream=codec_name,width,height,nb_frames,duration -of compact "$1"
    ffmpeg -loglevel error -y -i "$1" -vf fps=1,scale=480:-1,tile=5x10 -frames:v 1 contact.jpg
    ffmpeg -hide_banner -i "$1" -vf scale=640:-1,blackdetect=d=0.15:pix_th=0.03,freezedetect=n=-75dB:d=0.7 \
        -af ebur128=peak=true -f null - 2>&1 | grep -E 'black_start|freeze_start| I: .*LUFS$|Peak:' | tail -6
    echo "$work/contact.jpg" ;;
web) # the README's poster and the small copy the project site serves
    ffmpeg -loglevel error -y -i "$1" -c:v libx264 -preset slow -crf 25 -maxrate 4M -bufsize 8M -pix_fmt yuv420p \
        -c:a aac -b:a 128k -movflags +faststart "$repo/docs/video/litenotch.mp4"
    ffmpeg -loglevel error -y -ss 12.7 -i "$1" -frames:v 1 frame.png
    uv run -q --with pillow python - "$repo/docs/video/poster.jpg" <<'P'
import sys
from PIL import Image, ImageDraw
im = Image.open("frame.png").convert("RGB").resize((2560, 1440), Image.LANCZOS)
d = ImageDraw.Draw(im, "RGBA"); x, y, r = 1280, 555, 110
d.ellipse((x-r, y-r, x+r, y+r), fill=(0, 0, 0, 170), outline=(255, 255, 255, 230), width=8)
d.polygon([(x-36, y-56), (x-36, y+56), (x+61, y)], fill=(255, 255, 255, 255))
im.resize((1280, 720), Image.LANCZOS).save(sys.argv[1], quality=86)
P
    ls -l "$repo"/docs/video ;;
*) echo "unknown: $cmd"; exit 1 ;;
esac
