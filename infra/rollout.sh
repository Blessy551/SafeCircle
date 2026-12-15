#!/usr/bin/env bash
# Run in the existing production Compose directory. Never replace the database or its keys.
set -euo pipefail
stage=${1:?missing candidate directory}
[[ $stage =~ ^\.candidate\.[[:alnum:]]{8}$ && -d $stage && ! -L $stage ]]
exec 9>.deployment.lock
flock -n 9 || { echo 'Another rollout is active.' >&2; exit 1; }
files=(server app circle Caddyfile docker-compose.yml)
backup="$stage/previous"
mkdir "$backup"

healthy() {
  local running
  running=$(docker compose ps -q api) || return 1
  [[ -n $running && $(docker inspect --format '{{.Image}}' "$running") == "$expected" ]] || return 1
  local site=https://safecircle-app.duckdns.org
  local curl=(curl --fail --silent --show-error --max-time 6 --connect-timeout 3)
  "${curl[@]}" "$site/api/health" | python3 -c '
import json, sys
data = json.load(sys.stdin)
sys.exit(0 if data.get("status") == "ok" and data.get("mongo") == "ok" else 1)
' || return 1
  "${curl[@]}" "$site/" | cmp -s - app/index.html || return 1
  "${curl[@]}" "$site/circle/" | cmp -s - circle/index.html || return 1
  "${curl[@]}" "$site/flutter_bootstrap.js" | cmp -s - app/flutter_bootstrap.js || return 1
}

wait_ready() {
  local attempt
  for attempt in {1..15}; do
    if healthy; then return 0; fi
    sleep 4
  done
  return 1
}

restart() {
  docker compose up -d --no-deps --no-build --pull never --force-recreate api caddy
}

rollback() {
  trap - EXIT
  trap '' HUP INT TERM
  echo 'Deployment failed. Restoring previous release.' >&2
  for file in "${files[@]}"; do
    if [[ -e "$backup/$file" ]]; then
      if [[ -e "$file" ]]; then mv "$file" "$stage/failed-$file"; fi
      mv "$backup/$file" "$file"
    fi
  done
  docker image tag "$previous" "$tag"
  expected=$previous
  if restart && wait_ready; then
    echo 'Rollback verified.' >&2
    rm -rf -- "$stage"
  else
    echo 'Rollback health check failed. Immediate operator attention required.' >&2
  fi
  exit 1
}

# A pre-encryption API cannot read new writes, so it is not a safe rollback target.
trap 'rm -rf -- "$stage"' EXIT
[[ -s .env && -s .mongo-admin && -s .location-key.sha256 ]] || {
  echo 'Complete the initial security deployment and back up its keys first.' >&2
  exit 1
}
[[ $(grep '^LOCATION_KEY=' .env | sha256sum) == "$(cat .location-key.sha256)" ]]
for file in "${files[@]}"; do
  [[ -e "$file" && -e "$stage/$file" ]]
done
api=$(docker compose ps -q api)
previous=$(docker inspect --format '{{.Image}}' "$api")
expected=$previous
tag=$(docker inspect --format '{{.Config.Image}}' "$api")
[[ $tag == safecircle-api || $tag == safecircle-api:latest ]]
healthy || { echo 'Current release unhealthy. Aborting before changes.' >&2; exit 1; }
docker build -t safecircle-candidate:latest "$stage/server"
docker image tag "$previous" safecircle-rollback:latest

trap rollback EXIT
trap 'exit 1' HUP INT TERM
for file in "${files[@]}"; do
  mv "$file" "$backup/$file"
  mv "$stage/$file" "$file"
done
docker compose config --quiet
expected=$(docker image inspect --format '{{.Id}}' safecircle-candidate:latest)
docker image tag safecircle-candidate:latest "$tag"
restart
wait_ready
trap - EXIT HUP INT TERM
echo 'Production release verified.'
rm -rf -- "$stage"
