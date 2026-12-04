# SafeCircle

Safety companion for students: live trip sharing, one-tap SOS, and a deterministic agent layer for missed check-ins and route deviations.

## Local Development

1. Start MongoDB: `docker compose up -d`
2. Copy `.env.example` to `.env` and fill in `JWT_SECRET` and `JWT_REFRESH_SECRET`.
3. Server: `cd server && npm install && npm run dev`
4. Web circle view: `cd web && npm install && npm run dev`
5. Mobile app: `cd mobile && flutter pub get && flutter run`

## Deploy (Single AWS Instance or Render)

1. **Database**: Create a MongoDB Atlas M0 free-tier cluster, allow the server IP, and set `MONGO_URI`.
2. **Backend**: Build and run `/server` with `server/Dockerfile` (port `4000`) on a single EC2 instance or Render Web Service. Set `NODE_ENV=production`, `WEB_BASE_URL`, `APP_BASE_URL`, `JWT_SECRET`, and `JWT_REFRESH_SECRET`.
3. **Alerts**:
   - In development or before SES verification, set `ALERT_PROVIDER=console` so alerts log to stdout without AWS credentials.
   - For live email/SMS, set `ALERT_PROVIDER=aws`, `AWS_REGION`, `SES_FROM`, and `SNS_SENDER_ID`. In AWS SES sandbox mode, verify both `SES_FROM` and recipient emails before sending.
4. **Web**: Build `/web` (`npm run build`) and serve `web/dist` behind HTTPS (e.g. Render Static Site, S3 + CloudFront, or Nginx) pointing to the backend URL.
