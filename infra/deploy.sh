#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────────
# SafeCircle — build locally, deploy to EC2 (DuckDNS)
# Single subdomain, path-based routing
# ─────────────────────────────────────────────────

# --- Configuration (edit these) ---
SERVER_IP="3.109.53.170"              # Elastic IP from terraform output
SSH_KEY="./safecircle-deploy.pem"
SSH_USER="ubuntu"
REMOTE_DIR="/home/ubuntu/safecircle"

# DuckDNS — just the subdomain part (e.g. "safecircle-app")
DUCKDNS_SUB="safecircle-app"
DUCKDNS_TOKEN="${DUCKDNS_TOKEN:-}"   # export DUCKDNS_TOKEN=... before running

# Paths to local source
SERVER_SRC="../server"
FLUTTER_SRC="../mobile"
CIRCLE_SRC="../web"

# --- Derived ---
DOMAIN="${DUCKDNS_SUB}.duckdns.org"
SSH_CMD="ssh -i ${SSH_KEY} -o StrictHostKeyChecking=yes -o BatchMode=yes ${SSH_USER}@${SERVER_IP}"

# --- Validate ---
for var in SERVER_IP DUCKDNS_SUB DUCKDNS_TOKEN; do
  if [[ -z "${!var}" ]]; then
    echo "ERROR: Set ${var} at the top of this script" >&2
    exit 1
  fi
done

echo "=== Step 1: Point DuckDNS to ${SERVER_IP} ==="
echo -n "  ${DOMAIN} → ${SERVER_IP} ... "
RESP=$(curl -s "https://www.duckdns.org/update?domains=${DUCKDNS_SUB}&token=${DUCKDNS_TOKEN}&ip=${SERVER_IP}")
if [[ "${RESP}" == "OK" ]]; then
  echo "OK"
else
  echo "FAILED (response: ${RESP})"
  exit 1
fi

echo "=== Step 2: Build Flutter web ==="
(cd "${FLUTTER_SRC}" && flutter build web --release --pwa-strategy=none \
  --dart-define=SAFECIRCLE_API_URL=https://${DOMAIN}/api)

echo "=== Step 3: Build React circle-view ==="
(cd "${CIRCLE_SRC}" && npm ci && VITE_API_BASE_URL=https://${DOMAIN}/api \
  npx vite build --base=/circle/)

echo "=== Step 4: Create deployment bundle ==="
BUNDLE_DIR=$(mktemp -d)
trap "rm -rf ${BUNDLE_DIR}" EXIT

# Server source (whole directory — Docker builds on server)
cp -r "${SERVER_SRC}" "${BUNDLE_DIR}/server"
rm -rf "${BUNDLE_DIR}/server/node_modules" "${BUNDLE_DIR}/server/dist"

# Flutter web build
cp -r "${FLUTTER_SRC}/build/web" "${BUNDLE_DIR}/app"

# React circle-view build
cp -r "${CIRCLE_SRC}/dist" "${BUNDLE_DIR}/circle"

# Docker + Caddy config
cp docker-compose.prod.yml "${BUNDLE_DIR}/docker-compose.yml"
cp secure-start.sh "${BUNDLE_DIR}/secure-start.sh"
cp Caddyfile "${BUNDLE_DIR}/Caddyfile"
cp server/Dockerfile "${BUNDLE_DIR}/server/Dockerfile"

echo "=== Step 5: Upload to server ==="
${SSH_CMD} "mkdir -p ${REMOTE_DIR}"

# Tar, upload, extract
(cd "${BUNDLE_DIR}" && tar --exclude='server/.env*' czf - .) | \
  ${SSH_CMD} "cd ${REMOTE_DIR} && tar xzf -"

echo "=== Step 6: Generate .env (first deploy only) ==="
${SSH_CMD} "cd ${REMOTE_DIR} && if [ ! -f .env ]; then
  cat > .env << ENVEOF
NODE_ENV=production
PORT=4000

JWT_SECRET=\$(openssl rand -hex 32)
JWT_REFRESH_SECRET=\$(openssl rand -hex 32)

DOMAIN=${DOMAIN}

APP_BASE_URL=https://${DOMAIN}/api
WEB_BASE_URL=https://${DOMAIN}/circle
CORS_ORIGINS=https://${DOMAIN}

ALERT_PROVIDER=console

# Android app builds below this versionCode must update first (0 = no minimum).
MIN_ANDROID_VERSION_CODE=0

# Fill these after Terraform outputs, then set ALERT_PROVIDER=aws:
# AWS_ACCESS_KEY_ID=
# AWS_SECRET_ACCESS_KEY=
# AWS_REGION=ap-south-1
# SES_FROM=alerts@yourdomain.com
# Or real email only, over SMTP (SMS stays logged): set ALERT_PROVIDER=smtp and fill
# SMTP_HOST=smtp-relay.brevo.com
# SMTP_PORT=587
# SMTP_USER=
# SMTP_PASS=
# SMTP_FROM=SafeCircle <alerts@yourdomain.com>

ENVEOF
  echo '  .env created (edit AWS keys on server)'
else
  echo '  .env already exists, adding any missing settings'
  grep -q '^JWT_REFRESH_SECRET=' .env || echo \"JWT_REFRESH_SECRET=\$(openssl rand -hex 32)\" >> .env
  grep -q '^APP_BASE_URL=' .env || echo 'APP_BASE_URL=https://${DOMAIN}/api' >> .env
  grep -q '^WEB_BASE_URL=' .env || echo 'WEB_BASE_URL=https://${DOMAIN}/circle' >> .env
  grep -q '^MIN_ANDROID_VERSION_CODE=' .env || echo MIN_ANDROID_VERSION_CODE=0 >> .env
  sed -i '/^DEMO_ENABLED=/d' .env
fi
chmod 600 .env"

echo "=== Step 7: Start services ==="
${SSH_CMD} "cd ${REMOTE_DIR} && \
  export DOMAIN=${DOMAIN} && \
  bash secure-start.sh"

echo ""
echo "=== Done! ==="
echo ""
echo "  App:    https://${DOMAIN}"
echo "  API:    https://${DOMAIN}/api"
echo "  Circle: https://${DOMAIN}/circle"
echo ""
echo "  SSH:    ssh -i ${SSH_KEY} ${SSH_USER}@${SERVER_IP}"
echo "  Logs:   ssh ... 'cd ${REMOTE_DIR} && docker compose logs -f'"
echo ""
echo "  IMPORTANT: First deploy → SSH in and fill AWS keys in .env,"
echo "  then run:  docker compose restart api"
