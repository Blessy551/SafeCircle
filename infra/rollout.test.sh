#!/usr/bin/env bash
# Exercise rollout failure paths without production credentials or containers.
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/rollout.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
cd "$root"

docker() {
  case "$*" in
    'compose ps -q api') echo api ;;
    'inspect --format {{.Image}} api') cat active ;;
    'image inspect --format {{.Id}} safecircle-candidate:latest') echo safecircle-candidate:latest ;;
    'inspect --format {{.Config.Image}} api') echo safecircle-api ;;
    'image tag '*" safecircle-api") echo "$3" > active ;;
    'compose up '*)
      echo restart >> restarts
      if [[ $scenario == restart && $(cat active) != previous ]]; then return 1; fi ;;
    'build '*) [[ $scenario != build ]] ;;
    'compose config --quiet'|'image tag previous safecircle-rollback:latest') ;;
    *) echo "Unexpected command $*" >&2; exit 1 ;;
  esac
}

curl() {
  case "${!#}" in
    */api/health)
      if [[ $scenario == disconnected && $(cat active) != previous ]]; then
        echo '{"status":"ok","mongo":"disconnected"}'
      else
        echo '{"status":"ok","mongo":"ok"}'
      fi ;;
    */circle/) cat circle/index.html ;;
    */flutter_bootstrap.js) cat app/flutter_bootstrap.js ;;
    */) cat app/index.html ;;
    *) return 1 ;;
  esac
}
sleep() { :; }
export -f docker curl sleep
export scenario
for scenario in success restart disconnected build; do
  mkdir "$scenario"
  cd "$scenario"
  echo previous > active
  echo LOCATION_KEY=test > .env
  sha256sum < .env > .location-key.sha256
  echo test > .mongo-admin
  for folder in . .candidate.12345678; do
    mkdir -p "$folder"/{app,circle,server}
    for file in app/index.html app/flutter_bootstrap.js circle/index.html Caddyfile docker-compose.yml server/Dockerfile; do
      echo "$folder" > "$folder/$file"
    done
  done
  if bash "$script" .candidate.12345678; then
    [[ $scenario == success && $(cat active) == safecircle-candidate:latest ]]
    [[ $(cat app/index.html) == .candidate.12345678 ]]
  else
    [[ $scenario != success && $(cat active) == previous ]]
    for file in app/index.html circle/index.html Caddyfile docker-compose.yml server/Dockerfile; do
      [[ $(cat "$file") == . ]]
    done
    if [[ $scenario == build ]]; then
      [[ ! -e restarts ]]
    else
      [[ $(wc -l < restarts) -eq 2 ]]
    fi
  fi
  echo "Passed $scenario"
  cd ..
done
