#!/bin/bash
set -e

echo "=== Starting Blue-Green Deployment to Green (v2.0) ==="

# Load environment variables from .env if it exists
if [ -f .env ]; then
  echo "Loading environment variables from .env..."
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ ! "$line" =~ ^# ]] && [[ ! -z "$line" ]]; then
      export "$line"
    fi
  done < .env
fi

DB_USER=${POSTGRES_USER:-postgres}
DB_DB=${POSTGRES_DB:-postgres}
DB_PASSWORD=${POSTGRES_PASSWORD:-postgres}

# 1. Run Expand Migration
echo "1. Running Expand Database Migration (01_expand.sql)..."
docker compose exec -T -e PGPASSWORD="$DB_PASSWORD" db psql -U "$DB_USER" -d "$DB_DB" < scripts/migrations/01_expand.sql
echo "Expand migration successfully applied."

# 2. Start Green service
echo "2. Building and starting Green service (v2.0)..."
docker compose up -d --build green
echo "Green container started."

# 3. Wait for Green to be healthy/ready
echo "3. Waiting for Green service to be healthy and ready..."
max_attempts=30
attempt=1
until curl -s -f http://localhost:8082/health/ready > /dev/null; do
  if [ $attempt -eq $max_attempts ]; then
    echo "Error: Green service did not become ready in time."
    exit 1
  fi
  echo "Attempt $attempt/$max_attempts: Green is not ready yet. Waiting 2 seconds..."
  sleep 2
  attempt=$((attempt+1))
done
echo "Green service is healthy and ready!"

# 4. Run smoke tests on Green
echo "4. Running smoke tests on Green service..."
./scripts/smoke-test.sh http://localhost:8082
echo "Smoke tests passed successfully on Green!"

# 5. Switch traffic
echo "5. Switching traffic in Nginx load balancer to Green..."
if [ ! -f config/nginx.conf ]; then
  echo "Error: config/nginx.conf not found!"
  exit 1
fi
sed 's/server blue:8080;/server green:8080;/g' config/nginx.conf > config/nginx.conf.tmp
mv config/nginx.conf.tmp config/nginx.conf
echo "Updated config/nginx.conf to point to green:8080."

echo "Reloading Nginx load balancer configuration..."
docker compose exec -T nginx nginx -s reload
echo "Nginx reloaded successfully. Traffic switched to Green."

# 6. Shut down Blue
echo "6. Gracefully shutting down Blue service..."
docker compose stop blue
echo "Blue service stopped."

# 7. Run backfill migration
echo "7. Running Backfill Database Migration (02_backfill.sql)..."
docker compose exec -T -e PGPASSWORD="$DB_PASSWORD" db psql -U "$DB_USER" -d "$DB_DB" < scripts/migrations/02_backfill.sql
echo "Backfill migration successfully applied."

echo "=== Deployment Completed Successfully! ==="
exit 0
