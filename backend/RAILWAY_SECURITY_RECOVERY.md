# URGENT: Railway Postgres Abuse — Recovery Checklist

Railway stopped your Postgres service because it detected **outbound network scanning**.
This means the database was compromised and an attacker used it to probe other servers.
Follow every step below **in order** before redeploying.

---

## PHASE 1 — Stop the Bleeding (Do This Now)

### 1.1 Change the database password immediately

1. Go to **Railway Dashboard → Your Project → Postgres service → Variables**
2. Click the `DATABASE_URL` variable. Copy the current URL so you know the format.
3. In **Settings → Danger Zone**, click **Reset Password** (or recreate the DB service).
4. Railway will automatically update the `DATABASE_URL` environment variable for linked services.
   If not, update it manually.

### 1.2 Disable Public Networking on Postgres (CRITICAL — this is the root cause)

1. Railway Dashboard → Postgres service → **Settings** tab
2. Under **Networking**, find **Public Networking** → **Remove** / **Disable** it.
3. The database should ONLY be reachable from inside the Railway private network.
   Your backend service connects to it internally — it does NOT need a public port.

> **Why this matters**: When Public Networking is ON, Railway creates a public proxy URL
> like `crossover.proxy.rlwy.net:17104`. Anyone on the internet can reach your Postgres
> port directly, enabling brute-force and exploitation.

---

## PHASE 2 — Rotate All Compromised Credentials

All credentials that were ever in `.env` files or logs must be rotated, even if they
look harmless. An attacker who had DB access may have read your env vars.

### 2.1 Generate a new SECRET_KEY
```
python -c "import secrets; print(secrets.token_hex(32))"
```
Set the output as `SECRET_KEY` in Railway → Backend service → Variables.

> Warning: This will invalidate all existing JWT tokens — users will be logged out once.
> That is the correct and safe behavior after a compromise.

### 2.2 Rotate Razorpay keys
1. Log in to **Razorpay Dashboard → Settings → API Keys**
2. Regenerate both `Key ID` and `Key Secret` for your live account
3. Update `RAZORPAY_KEY_ID` and `RAZORPAY_KEY_SECRET` in Railway env vars
4. Update the same values in the Flutter mobile app build config if they are baked in

### 2.3 Rotate SendGrid API key (if configured)
1. SendGrid Dashboard → API Keys → Delete the old key → Create a new one
2. Update `SENDGRID_API_KEY` in Railway

### 2.4 Rotate Firebase service account (if FCM is enabled)
1. Firebase Console → Project Settings → Service accounts → Generate new private key
2. Update `FIREBASE_SERVICE_ACCOUNT_JSON` in Railway

---

## PHASE 3 — Run Database Hardening SQL

After changing the password and before redeploying, run the hardening script in
Railway's Postgres query tool:

**File:** `backend/SECURITY_HARDEN_DB.sql`

This script:
- Drops `dblink`, `postgres_fdw`, `pg_net`, `http` extensions (used for network scanning)
- Sets a 60-second global statement timeout
- Sets idle-in-transaction timeout to 120 seconds
- Revokes file-system access functions from public

To run it:
1. Railway Dashboard → Postgres service → **Query** tab (or connect via `railway connect`)
2. Paste the contents of `SECURITY_HARDEN_DB.sql` and execute

---

## PHASE 4 — Review and Redeploy

### 4.1 Set Railway environment variables correctly
Make sure the following are set as **Railway env vars** (NOT in any file):

| Variable | Value |
|---|---|
| `DATABASE_URL` | Set automatically by Railway — do not override |
| `SECRET_KEY` | New 64-char hex value from step 2.1 |
| `RAZORPAY_KEY_ID` | New key from step 2.2 |
| `RAZORPAY_KEY_SECRET` | New secret from step 2.2 |
| `SENDGRID_API_KEY` | New key from step 2.3 |
| `FIREBASE_SERVICE_ACCOUNT_JSON` | New key from step 2.4 |
| `CORS_ORIGINS` | `https://www.workmate4u.com,https://workmate4u.com,https://workmate4u.netlify.app` |
| `DEBUG` | `False` |
| `ENVIRONMENT` | `production` |

### 4.2 Do NOT put real credentials in any file
- `.env` should only contain placeholder / test values for local dev
- All production secrets must live in Railway environment variables only

### 4.3 Redeploy the backend service
After all env vars are updated and the SQL script has run, trigger a redeploy.

---

## PHASE 5 — Monitor

1. **Railway Logs**: watch for any connection errors or unusual queries after restart
2. **Razorpay**: check your transaction history for any unauthorized charges
3. **SendGrid**: check send history for any spam emails you didn't send
4. **Enable Railway Alerts** for your project (Settings → Notifications)

---

## What Was Fixed in Code

| File | Change |
|---|---|
| `backend/.env` | All real credentials replaced with placeholders |
| `backend/database.py` | PostgreSQL connection now enforces `sslmode=require`, `connect_timeout=10`, `statement_timeout=30s` |
| `backend/config.py` | Blocks known-weak SECRET_KEY values; requires 32+ char key in production |
| `backend/SECURITY_HARDEN_DB.sql` | New script to drop dangerous extensions and set DB-level timeouts |
| `.gitignore` | Added `backend/.env.*` and `.env.production` to prevent future leaks |
