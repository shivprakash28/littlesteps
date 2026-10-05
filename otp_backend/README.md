# LittleSteps OTP backend

This Node.js service handles SMS OTP delivery and validation, parent data synchronization, and read-only Admin APIs. The app's SQLite database remains the local source of truth; PostgreSQL stores the synchronized copy in its own `littlesteps` schema. Only the backend stores the provider verification ID temporarily and a keyed phone fingerprint for OTP registration tracking.

The app continues to work offline. Passwords, password hashes, app PINs, and OTPs are never synchronized. Password recovery changes the local password only; it is not a server-side login credential.

## Requirements and setup

- Node.js 22.13 or newer and npm.
- Run `npm install` in `otp_backend` to install the PostgreSQL driver.
- Copy `.env.example` to `.env` and set `MESSAGECENTRAL_CUSTOMER_ID` and a newly rotated `MESSAGECENTRAL_AUTH_TOKEN` on the backend host. Never pass these values to Flutter or include them in a mobile build.
- Start from the project folder with `node --env-file=otp_backend/.env otp_backend/server.mjs`.
- The service listens on `127.0.0.1:8081` by default. Keep it private and place it behind an HTTPS reverse proxy before connecting a phone. For a managed deployment, set its host, port, and persistent data directory through the backend environment.
- The backend creates `otp_backend/data/phone-registry.sqlite` and a private random key file on first start. Keep both files on persistent protected storage and exclude them from source control. Losing the key prevents existing phone fingerprints from matching; do not delete or regenerate it for a live service.
- The phone registry contains only keyed phone fingerprints for registrations completed through this service and phones that completed SMS password recovery. Legacy accounts remain on their device until they use SMS recovery; their records are not uploaded.
- Configure the Flutter build with `--dart-define=OTP_API_BASE_URL=https://your-backend-host`. This value is a public service URL, not a secret. An empty URL disables online OTP requests while the rest of the app remains offline-capable.

## API

- `POST /api/auth/send-registration-otp` — validates the Indian mobile number, rejects phones already registered through this backend, rate-limits, and sends a six-digit SMS.
- `POST /api/auth/verify-registration-otp` — validates the OTP with VerifyNow and returns a short-lived app registration reference.
- `POST /api/auth/complete-registration` — consumes the reference, records the keyed phone fingerprint, and (when PostgreSQL is configured) creates the central parent record and returns a device sync token. No password fields are accepted or stored centrally.
- `POST /api/auth/send-reset-otp` and `POST /api/auth/verify-reset-otp` — send and validate a password recovery OTP. Responses do not reveal account details.
- `POST /api/auth/reset-password` — consumes a phone-bound, one-time reset reference. The app then updates only the local password hash; the password and health records are not stored by this service.
- `GET /health` — reports service and provider readiness without returning configuration values.

Challenges expire after five minutes. Verification allows five attempts. OTP sends have a 60-second resend cooldown, up to five sends per phone and hour, plus an IP-based send limit. OTPs and passwords are never stored or written to logs. Provider verification IDs are only held in process memory and are discarded on successful validation or expiry.

The OTP challenge state is intentionally short-lived and in memory. Restarting the service invalidates outstanding OTPs; the user can request a new code. Do not run multiple backend instances without shared state and coordinated rate limits.

## Tests

Run all mocked backend tests with `node --test otp_backend/server.test.mjs otp_backend/central_api.test.mjs`. The tests do not send SMS or connect to a real PostgreSQL service. Real cross-device verification requires a configured PostgreSQL database, Admin account, reachable HTTPS deployment, rotated MessageCentral credentials, and a consenting test phone.
# Central database and Admin API

The server can optionally connect to PostgreSQL using `DATABASE_URL`. It creates tables only inside a dedicated `littlesteps` schema; it does not create, rename, or delete a PostgreSQL database. Choose a dedicated database yourself and set its connection string in the backend environment. Existing Android SQLite data is not migrated or modified by startup.

When PostgreSQL is configured, the server exposes these Admin routes: `POST /api/admin/login` and read-only `GET /api/admin/dashboard`, `/parents`, `/children`, `/vaccinations`, and `/growth`. Admin credentials are backend-only (`ADMIN_EMAIL`, `ADMIN_PASSWORD_HASH`). Generate the hash from the backend directory with:

```powershell
node generate-admin-hash.mjs
```

Set the password in a private terminal environment and store only the returned scrypt value as `ADMIN_PASSWORD_HASH`. Do not put an Admin password in Flutter build arguments. Admin API access tokens are random, kept in server memory, and expire when the backend restarts. Production must be behind HTTPS.

After a parent completes registration OTP, the app may send only the parent's UUID, name, email, and verified phone to create the central parent row. Passwords and local password hashes are never sent. The server issues a 30-day parent token; the app stores it using Android secure storage. While that token and network are available, child, vaccination, and growth changes are upserted using their existing UUIDs. Repeated sends do not create duplicate records. Vaccination card photos remain on the device and are not uploaded. The central API does not currently provide a second-device parent login or download/merge of another device's parent data; the Admin read APIs can view successfully synchronized data from any registered device.

Sync is best-effort after local writes. A network failure does not roll back or remove SQLite records. The next local write retries the full record set. Background/restart retry scheduling is not configured yet. Deletions are not propagated to the central database, so remove records only through the parent's device and treat Admin as read-only.

Development commands from `D:\Child\otp_backend`:

```powershell
npm install
Copy-Item .env.example .env
# Fill in DATABASE_URL, ADMIN_EMAIL, ADMIN_PASSWORD_HASH, and MessageCentral credentials in .env
node server.mjs
```

The phone must use a reachable HTTPS backend URL, not `localhost`, for OTP and Admin APIs. Set the Flutter compile-time value to that URL as `OTP_API_BASE_URL`. The server defaults to listening on 127.0.0.1:8081; change `OTP_HOST` for a private-network development server and use a TLS reverse proxy before exposing it outside the device.

