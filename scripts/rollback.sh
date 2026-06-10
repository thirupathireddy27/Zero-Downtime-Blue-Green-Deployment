#!/bin/bash
set -e

echo "=== Starting Rollback to Blue (v1.0) ==="

# 1. Ensure Blue service is running and healthy
echo "1. Ensuring Blue service is running..."
docker compose up -d blue

echo "Waiting for Blue service to be healthy and ready..."
max_attempts=30
attempt=1
until curl -s -f http://localhost:8081/health/ready > /dev/null; do
  if [ $attempt -eq $max_attempts ]; then
    echo "Error: Blue service did not become ready in time."
    exit 1
  fi
  echo "Attempt $attempt/$max_attempts: Blue is not ready yet. Waiting 2 seconds..."
  sleep 2
  attempt=$((attempt+1))
done
echo "Blue service is healthy and ready!"

# 2. Modify config/nginx.conf to point back to blue
echo "2. Reverting Nginx configuration to point to Blue..."
if [ ! -f config/nginx.conf ]; then
  echo "Error: config/nginx.conf not found!"
  exit 1
fi
sed 's/server green:8080;/server blue:8080;/g' config/nginx.conf > config/nginx.conf.tmp
mv config/nginx.conf.tmp config/nginx.conf
echo "Updated config/nginx.conf to point to blue:8080."

# 3. Reload Nginx
echo "3. Reloading Nginx load balancer configuration..."
docker compose exec -T nginx nginx -s reload
echo "Nginx reloaded successfully. Traffic reverted to Blue."

# 4. Stop Green container
echo "4. Shutting down Green service..."
docker compose stop green
echo "Green service stopped."

echo "=== Rollback Completed Successfully! ==="
exit 0
