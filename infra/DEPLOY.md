# SafeCircle Deployment Guide (DuckDNS + AWS)

Free HTTPS via a single DuckDNS subdomain + Let's Encrypt, running on one EC2 instance.

## Architecture

```
Browser ──HTTPS──▶ Caddy (auto-TLS)
                     ├── /api/*      → API container (port 4000)
                     ├── /socket.io  → API container (Socket.IO)
                     ├── /circle/*   → React circle-view (static)
                     └── /*          → Flutter web app (static)
                   MongoDB container (internal only)
```

Everything on one domain: `safecircle-app.duckdns.org`

---

## Prerequisites

| Tool | Install |
|------|---------|
| AWS CLI | `pip install awscli` or [installer](https://aws.amazon.com/cli/) |
| Terraform | `winget install HashiCorp.Terraform` |
| Flutter | Already installed |
| Node.js | Already installed |

You also need an **AWS account** with billing enabled.

---

## Step 1: Get a DuckDNS Subdomain

1. Go to [duckdns.org](https://www.duckdns.org/) and sign in (GitHub/Google/etc.)
2. You should already have `safecircle-app` created
3. Copy your **DuckDNS token** from the top of the page

> Don't point the subdomain to an IP yet — `deploy.sh` does that automatically.

---

## Step 2: Provision AWS Infrastructure

```bash
cd infra

# Configure AWS credentials (if not done)
aws configure
# Enter: Access Key, Secret Key, region: ap-south-1, output: json

# Copy and edit terraform vars
cp terraform.tfvars.example terraform.tfvars

# Create infrastructure
terraform init
terraform plan      # review what will be created
terraform apply     # type "yes" to confirm
```

This creates:
- EC2 `t3.small` with Docker pre-installed
- Elastic IP (static — survives reboots)
- Security group (ports 22, 80, 443)
- IAM user for SES/SNS alerts

Note the outputs:
```
elastic_ip          = "13.xxx.xxx.xxx"
ssh_command         = "ssh -i safecircle-deploy.pem ubuntu@13.xxx.xxx.xxx"
ses_access_key_id   = "AKIA..."
ses_secret_access_key = <sensitive>  # run: terraform output -raw ses_secret_access_key
```

---

## Step 3: Configure and Deploy

1. **Edit `deploy.sh`** — fill in the config section at the top:

```bash
SERVER_IP="13.xxx.xxx.xxx"        # from terraform output
DUCKDNS_SUB="safecircle-app"      # your DuckDNS subdomain
DUCKDNS_TOKEN="your-token-here"
```

2. **Run it** (from Git Bash or WSL on Windows):

```bash
chmod +x deploy.sh
./deploy.sh
```

What it does:
1. Points your DuckDNS subdomain to the Elastic IP
2. Builds Flutter web (API URL = `https://safecircle-app.duckdns.org/api`)
3. Builds React circle-view (with `/circle` base path)
4. Uploads everything to EC2
5. Generates `.env` with random JWT/encryption secrets (first deploy only)
6. Starts Docker Compose (Mongo + API + Caddy)

Caddy automatically gets an HTTPS certificate from Let's Encrypt. First request may take 10-20 seconds while the cert is provisioned.

---

## Step 4: Turn On Real Email

SSH into the server and edit `.env`:

```bash
ssh -i safecircle-deploy.pem ubuntu@<elastic-ip>
cd safecircle
nano .env
```

Until this is done (`ALERT_PROVIDER=console`), no email leaves the server: no verification codes, password codes
or SOS emails.

**Option A: SMTP with Brevo.** Email only; SMS stays logged. In Brevo, add and verify the sender address, and create
an SMTP key. Set these lines, replacing the existing `ALERT_PROVIDER` line:
```
ALERT_PROVIDER=smtp
SMTP_HOST=smtp-relay.brevo.com
SMTP_PORT=587
SMTP_USER=<SMTP login shown in Brevo>
SMTP_PASS=<SMTP key, not the account password>
SMTP_FROM=SafeCircle <alerts@yourdomain.com>
```

**Option B: AWS SES and SNS.** Set these lines, and see the SES sandbox note below:
```
AWS_ACCESS_KEY_ID=AKIA...         # from terraform output
AWS_SECRET_ACCESS_KEY=...         # terraform output -raw ses_secret_access_key
AWS_REGION=ap-south-1
SES_FROM=alerts@your-verified-email.com
ALERT_PROVIDER=aws
```

Then recreate the API. `docker compose restart` is not enough: it keeps the old settings.
```bash
docker compose up -d --no-deps --no-build --force-recreate api
docker compose exec api printenv ALERT_PROVIDER   # must show smtp or aws
```

---

## URL Layout

| Path | Serves |
|------|--------|
| `https://safecircle-app.duckdns.org/` | Flutter web app |
| `https://safecircle-app.duckdns.org/api/...` | Node.js API |
| `https://safecircle-app.duckdns.org/socket.io` | Socket.IO (live tracking) |
| `https://safecircle-app.duckdns.org/circle/...` | React circle view |

---

## AWS SES Sandbox Note

New AWS accounts start in the **SES sandbox** — you can only send email to **verified addresses**. To send alerts to any email:

1. Go to AWS Console → SES → Account dashboard
2. Click "Request production access"
3. Fill in the form (use case: transactional safety alerts)

Until approved, verify each recipient's email in SES → Verified identities.

---

## Common Operations

| Task | Command |
|------|---------|
| View logs | `ssh ... 'cd safecircle && docker compose logs -f'` |
| API logs only | `ssh ... 'cd safecircle && docker compose logs -f api'` |
| Restart all | `ssh ... 'cd safecircle && docker compose restart'` |
| Redeploy | Run `./deploy.sh` again |
| SSH in | `ssh -i safecircle-deploy.pem ubuntu@<elastic-ip>` |
| Stop everything | `ssh ... 'cd safecircle && docker compose down'` |
| Mongo shell | `ssh ... 'cd safecircle && docker compose exec mongo mongosh safecircle'` |

---

## Database backups

`backup.sh` saves the database to `backups/` on the server and keeps the newest 14 copies. Set it up once:

```bash
# From infra/ on your computer
scp -i safecircle-deploy.pem backup.sh ubuntu@<elastic-ip>:safecircle/

# On the server: run it once, then every night at 02:30 IST (21:00 UTC, the server's clock)
cd ~/safecircle && bash backup.sh
(crontab -l 2>/dev/null; echo '0 21 * * * cd /home/ubuntu/safecircle && bash backup.sh >> backups/backup.log 2>&1') | crontab -
```

Copies on the server are lost if its disk is. Download them regularly, or before any risky change:

```bash
scp -i safecircle-deploy.pem 'ubuntu@<elastic-ip>:safecircle/backups/*.gz' <a private folder>
```

The files hold names, emails and phone numbers: keep them private and never commit them. Store `.env` and
`.mongo-admin` in a password manager, apart from the backups. Without `LOCATION_KEY` from `.env`, saved
locations in a backup cannot be read.

To restore (this replaces the current data):

```bash
cd ~/safecircle && docker compose stop api
docker compose exec -T mongo sh -c 'mongorestore --drop --username maintenance --authenticationDatabase admin \
  --password "$(cat /run/secrets/mongo-admin)" --archive --gzip' < backups/<file>.archive.gz
docker compose start api
```

On a new server, put back the saved `.env` and `.mongo-admin`, run `bash secure-start.sh`, then restore.

---

## Estimated Monthly Cost

| Resource | Cost |
|----------|------|
| EC2 t3.small (on-demand) | ~$15/mo |
| Elastic IP (attached) | Free |
| EBS 20GB gp3 | ~$1.60/mo |
| Data transfer (first 100GB) | Free tier |
| DuckDNS | Free |
| Let's Encrypt | Free |
| **Total** | **~$17/mo** |

> To reduce cost: stop the instance when not demoing. Elastic IP charges ~$3.65/mo while the instance is stopped.

---

## Tear Down

```bash
# Stop services
ssh -i safecircle-deploy.pem ubuntu@<elastic-ip> \
  'cd safecircle && docker compose down'

# Destroy AWS resources
cd infra
terraform destroy    # type "yes"
```

This deletes the EC2 instance, Elastic IP, security group, and IAM user. DuckDNS subdomain stays (delete it manually at duckdns.org if you want).
