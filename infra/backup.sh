#!/usr/bin/env bash
# Nightly database backup. Install and restore steps are in DEPLOY.md, "Database backups".
# Saved locations stay encrypted in the dump: without LOCATION_KEY from .env they cannot be read.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
keep=14
mkdir -p backups
chmod 700 backups
file="backups/safecircle-$(date -u +%Y%m%dT%H%M%SZ).archive.gz"
trap 'rm -f -- "$file.part"' EXIT
docker compose exec -T mongo sh -c '
  mongodump --quiet --username maintenance --authenticationDatabase admin \
    --password "$(cat /run/secrets/mongo-admin)" --db safecircle --archive --gzip
' > "$file.part"
# A dry run reads the whole archive, so a cut-off dump fails here and older copies stay.
docker compose exec -T mongo sh -c '
  mongorestore --quiet --dryRun --username maintenance --authenticationDatabase admin \
    --password "$(cat /run/secrets/mongo-admin)" --archive --gzip
' < "$file.part"
mv -- "$file.part" "$file"
find backups -maxdepth 1 -name 'safecircle-*.archive.gz' | sort -r | tail -n "+$((keep + 1))" | while IFS= read -r old; do
  rm -f -- "$old"
done
echo "Saved $file ($(du -h "$file" | cut -f1))"
