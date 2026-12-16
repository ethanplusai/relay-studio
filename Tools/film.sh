#!/bin/bash
# Usage: Tools/film.sh project.tempu output.mp4
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
app="$root/build/TEMPU.app/Contents/MacOS/TEMPU"
if [[ $# != 2 || ! -f "$1" || "$2" != *.mp4 || -e "$2" ]]; then
  echo 'Provide a saved TEMPU project and a new .mp4 destination.' >&2
  exit 1
fi
[[ -x "$app" ]] || { echo 'Run ./build.sh first.' >&2; exit 1; }
command -v ffmpeg >/dev/null || { echo 'Install ffmpeg first.' >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/tempu-film.XXXXXX")
trap 'rm -rf "$work"' EXIT
echo 'Recording the arrangement and visible project chat. Review before sharing.' >&2
"$app" --film "$1" "$work/mix.wav" |
  ffmpeg -nostdin -v error -f rawvideo -pixel_format rgba -video_size 1440x960 \
    -framerate 30 -i pipe:0 -c:v libx264 -preset veryfast -crf 15 \
    -pix_fmt yuv420p "$work/session.mp4"
ffmpeg -nostdin -v error -i "$work/session.mp4" -i "$work/mix.wav" \
  -map 0:v -map 1:a -c:v copy -c:a aac -b:a 256k -movflags +faststart -n "$2"
