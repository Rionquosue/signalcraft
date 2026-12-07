#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
project="scbackend-${dir##*.}"
project=${project,,}
export SIGNALCRAFT_MEDIA_LIBRARY="$dir/medialibrary"
compose() { docker compose -p "$project" -f "$dir/compose.yaml" -f "$dir/suite.yaml" "$@"; }
cleanup() {
  if [[ -f "$dir/suite.yaml" ]]; then
    if [[ -n "${SC_SUITE_LOG_DIR:-}" ]]; then
      compose logs --no-color > "$SC_SUITE_LOG_DIR/$project-compose.log" 2>&1 || true
    fi
    compose down -v --remove-orphans
  fi
  if [[ -d "$dir/medialibrary" ]]; then
    docker run --rm --network none -v "$dir/medialibrary:/library" ruby:3.4 \
      ruby -rfileutils -e 'Dir.children("/library").each { |name| FileUtils.rm_rf(File.join("/library", name)) }'
  fi
  rm -rf -- "$dir"
}
trap cleanup EXIT
trap 'exit 124' TERM INT
cp deploy/compose.yaml "$dir/"
cp -r deploy/postgres-init "$dir/"
docker run --rm --network none --user "$(id -u):$(id -g)" \
  -v "$PWD/bin/setup-deploy:/setup:ro" -v "$dir:/fixture" ruby:3.4 \
  ruby /setup --public-url https://signalcraft.localhost --dir /fixture > /dev/null
chmod 0777 "$dir/medialibrary"
printf '\nmedia_chunk_bytes: 262144\n' >> "$dir/config/signalcraft.yml"
cat > "$dir/suite.yaml" <<'YAML'
services:
  postgres:
    image: postgres:16
    healthcheck:
      interval: 2s
  web:
    healthcheck:
      interval: 2s
    ports: !override
      - "127.0.0.1::3000"
  media:
    healthcheck:
      interval: 2s
    ports: !override
      - "127.0.0.1::3001"
  ffmpeg:
    environment:
      MAX_PIXELS: "${SC_FIXTURE_PIXEL_LIMIT:-16777216}"
      MAX_CONCURRENT_JOBS: "${SC_FIXTURE_ENCODERS:-1}"
      MAX_RETAINED_JOBS: "${SC_FIXTURE_QUEUE:-2}"
      MAX_JOBS_PER_CONSUMER: "${SC_FIXTURE_QUEUE:-2}"
networks:
  outbound:
    internal: true
YAML
if [[ "${1:-media}" == social ]]; then
  export SC_FIXTURE_PIXEL_LIMIT=40000000 SC_FIXTURE_ENCODERS=2 SC_FIXTURE_QUEUE=8
fi
compose up -d --no-build --pull never --wait --wait-timeout 180 web media worker ffmpeg
for service in web ffmpeg; do
  printf '%s image ' "$service"
  docker inspect --format '{{.Image}}' "$(compose ps -q "$service")"
done
if compose exec -T web ruby -rsocket -e 'Socket.tcp("ffmpeg", 8080, connect_timeout: 3)' 2>/dev/null; then
  echo "Web role unexpectedly reaches FFmpeg."
  exit 1
fi
compose exec -T worker ruby -rnet/http -e 'exit Net::HTTP.get_response(URI("http://ffmpeg:8080/health/ready")).code == "200"'
echo "PASS Web and media readiness; FFmpeg reachable from worker only."
python3 tests/real_ffmpeg.py "$dir" "$project" "$(compose port web 3000)" "$(compose port media 3001)" "${1:-media}"

for role in web media worker ffmpeg; do
  container=$(compose ps -q "$role")
  [[ "$(docker inspect --format '{{.State.Running}} {{.RestartCount}}' "$container")" == "true 0" ]]
done
echo "PASS Web, media, worker and FFmpeg stayed running without container restarts."
