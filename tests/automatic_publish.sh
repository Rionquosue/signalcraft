#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
base=$(realpath "$1")
scratch=$(mktemp -d)
project="$(docker compose -f "$base" config --format json | python3 -c 'import json,sys; print(json.load(sys.stdin)["name"])')"
compose() { docker compose -p "$project" -f "$base" -f "$scratch/override.yml" "$@"; }
cleanup() {
  local code=$?
  if (( code != 0 )); then compose logs --no-color cropffmpeg >&2 || true; fi
  compose rm -sf cropffmpeg >/dev/null 2>&1 || true
  rm -rf -- "$scratch"
}
trap cleanup EXIT
trap 'exit 124' TERM INT
export SC_CROP_FIXTURES="$scratch"
printf '%s\n' '{"consumers":[{"id":"test","keys":["local-backend-test-key-only-0123456789abcdef"]}]}' > "$scratch/keys.json"
cat > "$scratch/override.yml" <<'YAML'
services:
  tests:
    volumes:
      - "${SC_CROP_FIXTURES}:/crop-fixtures"
    environment:
      SC_REAL_CROP_DIR: /crop-fixtures
  cropffmpeg:
    image: ffmpeg-service:${FFMPEG_VERSION:-video-crop-tests}
    user: "10001:10001"
    mem_limit: 2g
    cpus: 2.0
    tmpfs:
      - /work:rw,noexec,nosuid,nodev,size=268435456,uid=10001,gid=10001,mode=0700
    environment:
      HTTP_ADDR: ":8080"
      WORK_DIR: /work
      MAX_UPLOAD_BYTES: "33554432"
      MAX_OUTPUT_BYTES: "33554432"
      STORAGE_BUDGET_BYTES: "134217728"
      API_KEYS_FILE: /fixture-keys.json
    volumes:
      - "${SC_CROP_FIXTURES}/keys.json:/fixture-keys.json:ro"
YAML
ffmpeg -nostdin -v error -filter_threads 1 -f lavfi -i 'color=red:s=640x360:r=8' \
  -f lavfi -i 'sine=frequency=440' -vf 'drawbox=x=320:y=0:w=320:h=360:color=blue:t=fill' \
  -t 1 -c:v libx264 -pix_fmt yuv420p -c:a aac -threads 1 "$scratch/wide.mp4"
ffmpeg -nostdin -v error -filter_threads 1 -i "$scratch/wide.mp4" -c:v libvpx-vp9 -an -threads 1 "$scratch/wide.webm"
ffmpeg -nostdin -v error -filter_threads 1 -f lavfi -i 'testsrc2=s=2400x1600' \
  -frames:v 1 -threads 1 "$scratch/large.png"
compose up -d --no-build --pull never --wait --wait-timeout 75 cropffmpeg
compose run --rm -e PARALLEL_WORKERS=1 tests sh -ec 'mkdir -p "$HOME"; bin/rails test test/addons/tiktok_test.rb test/addons/bluesky_test.rb test/addons/x_test.rb -n /real_encoder/'
PYTHONPATH=tests PYTHONDONTWRITEBYTECODE=1 python3 - "$scratch" <<'PY'
from pathlib import Path
import subprocess
import sys
from media_formats import probe

root = Path(sys.argv[1])
for filename, codec, size in (
    ("tiktok-auto.mp4", "h264", (640, 360)),
    ("x-auto.mp4", "h264", (640, 360)),
    ("youtube-original.mp4", "h264", (640, 360)),
    ("tiktok-crop-right.mp4", "h264", (198, 352)),
    ("tiktok-crop.mp4", "h264", (198, 352)),
    ("bluesky-auto.jpg", "mjpeg", (2000, 1333)),
):
    output = root / filename
    stream = probe(output)["streams"][0]
    assert (stream["codec_name"], stream["width"], stream["height"]) == (codec, *size), stream
    print(f"PASS Mock upload {filename}: {codec} at {size[0]}×{size[1]}.")
source = probe(root / "wide.mp4")
cropped = probe(root / "tiktok-crop.mp4")
assert len(cropped["streams"]) == 2 and cropped["streams"][1]["codec_name"] == "aac"
assert abs(float(cropped["format"]["duration"]) - float(source["format"]["duration"])) <= 0.13
def pixel_at(filename):
    return subprocess.check_output(["ffmpeg", "-v", "error", "-i", str(root / filename),
                                    "-frames:v", "1", "-vf", "scale=1:1", "-pix_fmt", "rgb24",
                                    "-f", "rawvideo", "-"], timeout=10)

r, g, b = pixel_at("tiktok-crop-right.mp4")
assert b > 200 and r < 50 and g < 50, (r, g, b)
r, g, b = pixel_at("tiktok-crop.mp4")
assert r > 200 and g < 50 and b < 50, (r, g, b)
assert (root / "tiktok-crop.mp4").read_bytes() == (root / "tiktok-crop-left.mp4").read_bytes()
print("PASS Redo changed the preview from the blue right edge to the red left edge. "
      "TikTok received the approved bytes with audio and duration preserved.")
PY
