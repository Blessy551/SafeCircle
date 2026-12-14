#!/usr/bin/env bash
set -euo pipefail
umask 077

# Preserve credentials across upgrades, including installations with an existing volume.
ensure_secret() {
  if ! grep -q "^$1=" .env; then
    if [ -f .location-key.sha256 ]; then
      echo "Missing $1. Restore the original .env before deploying." >&2
      exit 1
    fi
    value=$(openssl rand -hex 32)
    printf '\n%s=%s\n' "$1" "$value" >> .env
  fi
  grep -Eq "^$1=[a-f0-9]{64}$" .env
}
ensure_secret LOCATION_KEY
ensure_secret MONGO_PASSWORD
grep -q '^MONGO_USER=' .env || echo MONGO_USER=safecircle >> .env
grep -Eq '^MONGO_USER=[a-zA-Z0-9_]+$' .env
digest=$(grep '^LOCATION_KEY=' .env | sha256sum)
if [ -f .location-key.sha256 ]; then
  if [ "$digest" != "$(cat .location-key.sha256)" ]; then
    echo 'Location key changed. Restore the original key.' >&2
    exit 1
  fi
else
  echo "$digest" > .location-key.sha256
fi
if [ ! -f .mongo-admin ]; then
  openssl rand -hex 32 > .mongo-admin
fi
docker compose build api
docker compose up -d --wait mongo
# The localhost exception permits creating the first user on both new and existing volumes.
docker compose exec -T mongo mongosh --quiet --eval '
  const admin = db.getSiblingDB("admin");
  const password = require("fs").readFileSync("/run/secrets/mongo-admin","utf8").trim();
  try {
    admin.auth("maintenance", password);
  } catch (err) {
    if (err.code !== 18) throw err;
    admin.createUser({user:"maintenance",pwd:password,roles:["root"]});
    admin.auth("maintenance", password);
  }
  const app = db.getSiblingDB("safecircle");
  const user = process.env.MONGO_USER;
  if (!app.getUser(user)) {
    app.createUser({user, pwd:process.env.MONGO_PASSWORD, roles:["readWrite"]});
  }
'
docker compose exec -T mongo mongosh --quiet --eval '
  const app = db.getSiblingDB("safecircle");
  app.auth(process.env.MONGO_USER, process.env.MONGO_PASSWORD);
  app.trips.findOne({}, {_id:1});
  print("Database authentication ready");
'
docker compose up -d --force-recreate api
docker compose up -d --force-recreate caddy
