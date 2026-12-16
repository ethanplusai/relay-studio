#!/bin/bash
# Run on a logged-in Mac with a built app, FFmpeg and Node.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/tempu-replay-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
node > "$work/short session.tempu" <<'JS'
const song = require('./Web/song').demo();
song.bars = 2;
song.tracks = song.tracks.slice(0, 2);
for (const track of song.tracks) track.clips = [[0, 8, 0]];
song.chat = [{me:true,text:"Play two bars."},{me:false,text:"Ready."}];
console.log(JSON.stringify({song, audio:{}}));
JS
./Tools/film.sh "$work/short session.tempu" "$work/replay.mp4"
if ./Tools/film.sh "$work/short session.tempu" "$work/replay.mp4"; then
  echo 'Existing film was overwritten' >&2
  exit 1
fi
ffprobe -v error -show_streams -of json "$work/replay.mp4" > "$work/probe.json"
node - "$work/probe.json" <<'JS'
const assert = require('node:assert/strict');
const {streams:[video,audio]} = require(process.argv[2]);
assert.equal(video.codec_name, 'h264');
assert.equal(audio.codec_name, 'aac');
assert.equal(video.width, 1440);
assert.equal(video.height, 960);
assert.ok(Math.abs(audio.duration - 480 / 102) < 0.04);
assert.ok(Math.abs(video.duration - audio.duration) < 0.04);
JS
changes=$(ffmpeg -v error -i "$work/replay.mp4" -map 0:v -f framemd5 - |
  awk -F, '/^0,/ {print $6}' | sort -u | wc -l)
[[ "$changes" -gt 10 ]] || { echo 'Frozen replay' >&2; exit 1; }
echo 'PASS • session replay, transport movement and A/V timing'
