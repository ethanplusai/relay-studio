"""Reframe the first sixteen bars of a TEMPU session film for a phone."""

import argparse
import subprocess
from pathlib import Path

# Seconds at 100 BPM, center X/Y and width in capture points. Start on the
# chat, reveal the whole session, then move across the first few layers.
CAMERA = [
    (0, 1210, 290, 460),
    (5.8, 1232, 298, 414),
    (7.5, 720, 480, 1440),
    (8.9, 384, 480, 768),
    (9.55, 324, 541, 648),
    (13.7, 330, 540, 660),
    (16.4, 384, 480, 768),
    (18.45, 384, 480, 768),
    (19.2, 285, 406, 570),
    (22.4, 310, 410, 620),
    (24.4, 384, 480, 768),
    (28, 410, 480, 768),
    (32, 488, 480, 768),
    (35, 720, 480, 1440),
    (38.4, 720, 480, 1440),
]


def motion(column, bpm):
    """Ease between consecutive keyframes using the output frame counter."""
    expression = str(CAMERA[0][column])
    for a, b in zip(CAMERA, CAMERA[1:]):
        delta = b[column] - a[column]
        if delta:
            start, end = [round(key[0] * 3000 / bpm) for key in (a, b)]
            phase = f"clip((on-{start})/{end-start},0,1)"
            expression += f"+({delta}/2)*(1-cos(PI*{phase}))"
    return expression


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("film", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--bpm", type=float, required=True)
    args = parser.parse_args()
    if not 40 <= args.bpm <= 240 or args.output.suffix != ".mp4":
        parser.error("Use the session tempo (40–240 BPM) and a new .mp4 output.")
    duration = 16 * 240 / args.bpm
    x, y, width = (motion(i, args.bpm) for i in (1, 2, 3))
    filters = (
        "pad=1440:1800:0:420:color=0x0e0f11,scale=2880:3600:flags=bicubic,"
        f"format=yuv444p,zoompan=z='1440/({width})':x='2*({x})-iw/zoom/2':"
        f"y='2*(420+{y})-ih/zoom/2':d=1:fps=30:s=1080x1350,format=yuv420p"
    )
    subprocess.run([
        "ffmpeg", "-nostdin", "-n", "-v", "error", "-i", args.film.resolve(),
        "-t", str(duration), "-vf", filters, "-af", f"afade=t=out:st={duration-.58}:d=0.58",
        "-c:v", "libx264", "-preset", "veryfast", "-crf", "15",
        "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart", args.output.resolve()
    ], check=True)


if __name__ == "__main__":
    main()
