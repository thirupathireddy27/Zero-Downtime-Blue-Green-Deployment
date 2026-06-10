# Zero-Downtime Blue-Green Deployment System with Database Migration

This repository contains a complete, automated blue-green deployment system for a web application utilizing Docker, Nginx, PostgreSQL, and shell scripts. It implements zero-downtime database migrations using the **expand-contract pattern**, dynamic traffic switching, readiness/liveness health checks, and graceful shutdowns.

## System Architecture

The project consists of four orchestrated Docker services:
- **`db`**: A PostgreSQL 15 database service holding shared application state.
- **`blue`**: The v1.0 version of the application running on internal port `8080`.
- **`green`**: The v2.0 version of the application running on internal port `8080` (with dynamic feature flags).
- **`nginx`**: An Nginx load balancer acting as a reverse proxy, listening on port `80` inside the container (mapped to host port `8080`).

```mermaid
graph TD
    Client[Client / http://localhost:8080] --> Nginx[Nginx Load Balancer]
    Nginx -->|Upstream: app_backend| ActiveBackend[Active App: Blue or Green]
    ActiveBackend --> DB[(PostgreSQL Database)]
```

---

## File Structure

```
├── .env.example              # Template for environment variables
├── .env                      # Local environment variables configuration
├── docker-compose.yml        # Orchestrates db, blue, green, and nginx containers
├── README.md                 # Project documentation
├── config/
│   └── nginx.conf            # Nginx upstream configuration
├── blue/
│   ├── Dockerfile            # Container definition for Blue v1.0
│   ├── package.json          # Node dependencies for Blue v1.0
│   └── server.js             # API Logic & Graceful Shutdown (v1.0)
├── green/
│   ├── Dockerfile            # Container definition for Green v2.0
│   ├── package.json          # Node dependencies for Green v2.0
│   └── server.js             # API Logic & Graceful Shutdown (v2.0)
└── scripts/
    ├── smoke-test.sh         # CRUD API validation script
    ├── deploy-green.sh       # Automates upgrade to Green (v2.0)
    ├── rollback.sh           # Automates fallback to Blue (v1.0)
    └── migrations/
        ├── 01_expand.sql     # Schema modification: Add nullable columns
        ├── 02_backfill.sql   # Data migration: Populate defaults in nullable columns
        └── 03_contract.sql   # Schema modification: Apply NOT NULL constraint
```

---

## Environment Configuration

Create a `.env` file at the project root based on `.env.example`:
```ini
POSTGRES_USER=postgres
POSTGRES_PASSWORD=postgres
POSTGRES_DB=postgres
DATABASE_URL=postgresql://postgres:postgres@db:5432/postgres

# Feature flags for Green (v2.0)
FEATURE_PHONE_NUMBER=true
FEATURE_PROFILE_PICTURE=false
```

---

## Getting Started

### 1. Launch the Initial (Blue) Environment
Run the following command to build and launch all containers:
```bash
docker compose up -d --build
```
Verify that all four containers start and report as healthy:
```bash
docker compose ps
```
At this point:
- The host port `8080` routes all traffic to the **Blue** service (v1.0).
- Checking `http://localhost:8080/api/version` will return:
  ```json
  {"version":"1.0.0","environment":"blue"}
  ```

---

## Expand-Contract Database Migration

To perform zero-downtime database schema changes, we use the **Expand-Contract Pattern**:

1. **Expand (`01_expand.sql`)**: 
   - We add the new columns (`phone_number`, `profile_picture_url`) as **nullable** columns.
   - The Blue v1.0 application continues running without any issues, ignoring these new columns.
2. **Deploy Green**:
   - The Green v2.0 application is launched. It supports both old and new columns.
   - If feature flags are disabled, it ignores the new columns. If enabled, it writes to them.
3. **Switch Traffic**: Nginx is reconfigured to route client traffic to the Green service.
4. **Shutdown Blue**: The Blue v1.0 application is stopped gracefully.
5. **Backfill (`02_backfill.sql`)**: 
   - We run a data migration to populate any NULL fields in the new columns with default values.
6. **Contract (`03_contract.sql`)**:
   - The `phone_number` column constraint is modified to `NOT NULL`. Because we backfilled first, this constraint applies successfully without downtime or errors.

---

## Deployment and Rollback Procedures

### Automated Deployment to Green
Run the deployment script to upgrade the active version to Green (v2.0):
```bash
# On Unix-like environments or Git Bash:
./scripts/deploy-green.sh
```
The script automates the following sequence:
1. Executes `01_expand.sql` against the database container.
2. Starts the `green` application service container.
3. Polls `http://localhost:8082/health/ready` until it becomes healthy.
4. Executes `./scripts/smoke-test.sh http://localhost:8082` to run CRUD tests directly on Green.
5. Edits `config/nginx.conf` to point the upstream server to `green:8080` and reloads Nginx configuration (`nginx -s reload`).
6. Gracefully stops the `blue` container.
7. Executes `02_backfill.sql` to backfill existing records.

### Automated Rollback to Blue
If any issues arise, roll back to Blue (v1.0) immediately:
```bash
./scripts/rollback.sh
```
The script automates the following sequence:
1. Starts the `blue` container (`docker compose up -d blue`).
2. Polls `http://localhost:8081/health/ready` until it is ready.
3. Edits `config/nginx.conf` to point the upstream back to `blue:8080` and reloads Nginx.
4. Gracefully stops the `green` container.

---

## Verification and Testing

### 1. Health Probe Endpoints
Both Blue and Green applications expose:
- `GET /health`: Basic health check. Returns `200 OK` with `{"status":"healthy"}`.
- `GET /health/live`: Liveness check. Returns `200 OK` (`{"status":"live"}`) as long as the process hasn't crashed.
- `GET /health/ready`: Readiness check. Returns `200 OK` (`{"status":"ready"}`) if the DB connection is active. Returns `503 Service Unavailable` if the DB is down or the app is shutting down.

### 2. Graceful Shutdown Verification
When a container is stopped (`docker compose stop blue` or `docker compose stop green`):
- The application intercepts `SIGTERM`.
- The `/health/ready` probe immediately starts returning `503 Service Unavailable`.
- The `/health/live` probe continues to return `200 OK` to signify the container hasn't crashed.
- The server stops accepting new connections but allows active, in-flight requests to complete within a 15-second grace period before shutting down the database pool and exiting.

### 3. Smoke Test Validation
The smoke test script (`scripts/smoke-test.sh`) automates verification of CRUD operations:
```bash
./scripts/smoke-test.sh http://localhost:8080
```
It tests:
- `POST /api/users` (Expected: 201 Created)
- `GET /api/users/{id}` (Expected: 200 OK)
- `PUT /api/users/{id}` (Expected: 200 OK)
- `DELETE /api/users/{id}` (Expected: 204 No Content)
- `GET /api/users/{id}` (Expected: 404 Not Found)

### 4. Dynamic Feature Flags Verification (Green)
The Green application features two flags: `phoneNumber` and `profilePicture`.
- **Query feature states**: `GET /api/features`
- **Toggle feature flag**: `PUT /api/features/{name}` with `{"enabled": true/false}`
  - Example:
    ```bash
    curl -X PUT -H "Content-Type: application/json" -d '{"enabled":true}' http://localhost:8080/api/features/profilePicture
    ```
- When a flag is **enabled**, the field is saved on POST/PUT and returned in GET responses.
- When a flag is **disabled**, the field is ignored during POST/PUT and omitted from GET responses.
