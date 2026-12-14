# ─────────────────────────────────────────────────
# SafeCircle — build locally, deploy to EC2 (DuckDNS)
# Single subdomain, path-based routing
# Run from: infra/ directory in PowerShell
# ─────────────────────────────────────────────────

$ErrorActionPreference = "Stop"

# --- Configuration ---
$SERVER_IP    = "3.109.53.170"
$SSH_KEY      = ".\safecircle-deploy.pem"
$SSH_USER     = "ubuntu"
$REMOTE_DIR   = "/home/ubuntu/safecircle"

$DUCKDNS_SUB   = "safecircle-app"
$DUCKDNS_TOKEN = $env:DUCKDNS_TOKEN

# Paths to local source (relative to infra/)
$SERVER_SRC  = "..\server"
$FLUTTER_SRC = "..\mobile"
$CIRCLE_SRC  = "..\web"

# --- Derived ---
$DOMAIN  = "$DUCKDNS_SUB.duckdns.org"
$SSH_CMD = "ssh -i $SSH_KEY -o StrictHostKeyChecking=yes -o BatchMode=yes $SSH_USER@$SERVER_IP"

# --- Validate ---
if (-not $SERVER_IP -or -not $DUCKDNS_SUB -or -not $DUCKDNS_TOKEN) {
    Write-Error "ERROR: Fill in SERVER_IP, DUCKDNS_SUB, DUCKDNS_TOKEN at the top"
    exit 1
}

# ─── Step 1: Point DuckDNS ───
Invoke-Expression "$SSH_CMD true"
if ($LASTEXITCODE) { throw "Verify the server host key independently and add it to known_hosts before deploying." }
Write-Host "`n=== Step 1: Point DuckDNS to $SERVER_IP ===" -ForegroundColor Cyan
$resp = Invoke-RestMethod "https://www.duckdns.org/update?domains=$DUCKDNS_SUB&token=$DUCKDNS_TOKEN&ip=$SERVER_IP"
if ($resp -eq "OK") { Write-Host "  OK" } else { Write-Error "  DuckDNS update failed: $resp"; exit 1 }

# ─── Step 2: Build Flutter web ───
Write-Host "`n=== Step 2: Build Flutter web ===" -ForegroundColor Cyan
Push-Location $FLUTTER_SRC
flutter build web --release --pwa-strategy=none --dart-define="SAFECIRCLE_API_URL=https://$DOMAIN/api"
if ($LASTEXITCODE) { Pop-Location; throw "Frontend build failed." }
Pop-Location

# ─── Step 3: Build React circle-view (Vite) ───
Write-Host "`n=== Step 3: Build React circle-view ===" -ForegroundColor Cyan
Push-Location $CIRCLE_SRC
# Vite uses VITE_* env vars; base sets the public path for /circle/ routing
$env:VITE_API_BASE_URL = "/api"
npm run build -- --base=/circle/
if ($LASTEXITCODE) { Pop-Location; throw "Frontend build failed." }
if (Test-Path "Env:\VITE_API_BASE_URL") { Remove-Item Env:\VITE_API_BASE_URL }
Pop-Location

# ─── Step 4: Create deployment bundle ───
Write-Host "`n=== Step 4: Create deployment bundle ===" -ForegroundColor Cyan
$BUNDLE = Join-Path $env:TEMP "safecircle-bundle"
if (Test-Path $BUNDLE) { Remove-Item $BUNDLE -Recurse -Force }
New-Item $BUNDLE -ItemType Directory | Out-Null

# Server source (exclude node_modules and dist)
Copy-Item $SERVER_SRC -Destination "$BUNDLE\server" -Recurse
if (Test-Path "$BUNDLE\server\node_modules") { Remove-Item "$BUNDLE\server\node_modules" -Recurse -Force }
if (Test-Path "$BUNDLE\server\dist")         { Remove-Item "$BUNDLE\server\dist" -Recurse -Force }

Get-ChildItem -LiteralPath "$BUNDLE\server" -Filter ".env*" -File -Force | Remove-Item -Force

# Flutter web build
Copy-Item "$FLUTTER_SRC\build\web" -Destination "$BUNDLE\app" -Recurse

# React circle-view build (Vite outputs to dist/)
Copy-Item "$CIRCLE_SRC\dist" -Destination "$BUNDLE\circle" -Recurse

# Docker + Caddy config
Copy-Item "docker-compose.prod.yml" -Destination "$BUNDLE\docker-compose.yml"
Copy-Item "secure-start.sh" -Destination "$BUNDLE\secure-start.sh"
Copy-Item "Caddyfile" -Destination "$BUNDLE\Caddyfile"
Copy-Item "server\Dockerfile" -Destination "$BUNDLE\server\Dockerfile" -Force

# ─── Step 5: Upload to server ───
Write-Host "`n=== Step 5: Upload to server ===" -ForegroundColor Cyan

# Create tar.gz using tar (built into Windows 10+)
$TAR_FILE = Join-Path $env:TEMP "safecircle-bundle.tar.gz"
if (Test-Path $TAR_FILE) { Remove-Item $TAR_FILE -Force }
Push-Location $BUNDLE
tar czf $TAR_FILE .
if ($LASTEXITCODE) { throw "Deployment command failed." }
Pop-Location

# Create remote dir and upload
Invoke-Expression "$SSH_CMD `"mkdir -p $REMOTE_DIR`""
if ($LASTEXITCODE) { throw "Deployment command failed." }

# scp the tarball
scp -i $SSH_KEY -o StrictHostKeyChecking=yes -o BatchMode=yes $TAR_FILE "${SSH_USER}@${SERVER_IP}:${REMOTE_DIR}/bundle.tar.gz"
if ($LASTEXITCODE) { throw "Deployment command failed." }

# Extract on server
Invoke-Expression "$SSH_CMD `"cd $REMOTE_DIR && tar xzf bundle.tar.gz && rm bundle.tar.gz`""
if ($LASTEXITCODE) { throw "Deployment command failed." }

# ─── Step 6: Generate .env (first deploy only) ───
Write-Host "`n=== Step 6: Generate .env ===" -ForegroundColor Cyan

$envScript = @"
set -e
umask 077
cd $REMOTE_DIR && if [ ! -f .env ]; then
  JWT_SECRET=`$(openssl rand -hex 32)
  JWT_REFRESH_SECRET=`$(openssl rand -hex 32)
  cat > .env << ENVEOF
NODE_ENV=production
PORT=4000

JWT_SECRET=`$JWT_SECRET
JWT_REFRESH_SECRET=`$JWT_REFRESH_SECRET

DOMAIN=$DOMAIN

APP_BASE_URL=https://$DOMAIN/api
WEB_BASE_URL=https://$DOMAIN/circle
CORS_ORIGINS=https://$DOMAIN

ALERT_PROVIDER=console

# Android app builds below this versionCode must update first (0 = no minimum).
MIN_ANDROID_VERSION_CODE=0

# Fill these after deploy, then set ALERT_PROVIDER=aws:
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
  echo '.env created'
else
  echo '.env already exists - adding any missing settings'
  grep -q '^JWT_REFRESH_SECRET=' .env || echo JWT_REFRESH_SECRET=`$(openssl rand -hex 32) >> .env
  grep -q '^APP_BASE_URL=' .env || echo APP_BASE_URL=https://$DOMAIN/api >> .env
  grep -q '^WEB_BASE_URL=' .env || echo WEB_BASE_URL=https://$DOMAIN/circle >> .env
  grep -q '^MIN_ANDROID_VERSION_CODE=' .env || echo MIN_ANDROID_VERSION_CODE=0 >> .env
  sed -i '/^DEMO_ENABLED=/d' .env
fi
chmod 600 .env
"@

# Send the script base64-encoded so PowerShell never re-parses it locally
# (re-parsing ran $(openssl ...) on Windows) and line endings stay LF.
$envScript = $envScript.Replace("`r`n", "`n")
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($envScript))
Invoke-Expression "$SSH_CMD `"echo $b64 | base64 -d | bash`""
if ($LASTEXITCODE) { throw "Deployment command failed." }

# ─── Step 7: Start services ───
Write-Host "`n=== Step 7: Start services ===" -ForegroundColor Cyan
Invoke-Expression "$SSH_CMD `"cd $REMOTE_DIR && export DOMAIN=$DOMAIN && bash secure-start.sh`""
if ($LASTEXITCODE) { throw "Deployment command failed." }

# ─── Done ───
Write-Host "`n=== Done! ===" -ForegroundColor Green
Write-Host ""
Write-Host "  App:    https://$DOMAIN"
Write-Host "  API:    https://$DOMAIN/api"
Write-Host "  Circle: https://$DOMAIN/circle"
Write-Host ""
Write-Host "  SSH:    ssh -i $SSH_KEY $SSH_USER@$SERVER_IP"
Write-Host "  Logs:   ssh -i $SSH_KEY $SSH_USER@$SERVER_IP 'cd $REMOTE_DIR && docker compose logs -f'"
Write-Host ""
Write-Host "  IMPORTANT: First deploy -> SSH in and fill AWS keys in .env," -ForegroundColor Yellow
Write-Host "  then run:  docker compose up -d --force-recreate api" -ForegroundColor Yellow

# Cleanup
Remove-Item $BUNDLE -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item $TAR_FILE -Force -ErrorAction SilentlyContinue