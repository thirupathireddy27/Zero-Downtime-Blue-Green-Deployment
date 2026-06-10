#!/bin/bash
# Exit immediately if a command exits with a non-zero status
set -e

# Make sure base URL is provided
if [ -z "$1" ]; then
  echo "Error: Base URL is required."
  echo "Usage: $0 <base-url>"
  exit 1
fi

BASE_URL="$1"
echo "Starting smoke test against: $BASE_URL"

# Cleanup temp files on exit
cleanup() {
  rm -f response.json
}
trap cleanup EXIT

# 1. Create a user
echo "1. Creating user..."
STATUS=$(curl -s -o response.json -w "%{http_code}" \
  -H "Content-Type: application/json" \
  -d '{"username": "smoketest", "email": "smoke@test.com"}' \
  "$BASE_URL/api/users")

if [ "$STATUS" -ne 201 ]; then
  echo "FAIL: Create user returned status $STATUS (expected 201)"
  cat response.json
  exit 1
fi

echo "User created successfully. Response:"
cat response.json
echo ""

# Extract user ID using standard grep and text processing
USER_ID=$(grep -o -E '"id":[^,]+' response.json | head -n1 | cut -d: -f2 | tr -d '"' | tr -d ' ' | tr -d '}')
if [ -z "$USER_ID" ]; then
  echo "FAIL: Could not extract user ID from response"
  exit 1
fi
echo "Extracted User ID: $USER_ID"

# Verify response fields
if ! grep -q '"username":"smoketest"' response.json; then
  echo "FAIL: Created user response does not contain correct username"
  exit 1
fi
if ! grep -q '"email":"smoke@test.com"' response.json; then
  echo "FAIL: Created user response does not contain correct email"
  exit 1
fi

# 2. Get the user
echo "2. Fetching user with ID $USER_ID..."
STATUS=$(curl -s -o response.json -w "%{http_code}" "$BASE_URL/api/users/$USER_ID")

if [ "$STATUS" -ne 200 ]; then
  echo "FAIL: Get user returned status $STATUS (expected 200)"
  exit 1
fi

if ! grep -q '"username":"smoketest"' response.json; then
  echo "FAIL: Fetched user does not contain correct username"
  exit 1
fi

# 3. Update the user
echo "3. Updating user with ID $USER_ID..."
STATUS=$(curl -s -o response.json -w "%{http_code}" \
  -X PUT \
  -H "Content-Type: application/json" \
  -d '{"username": "smoketest_updated", "email": "smoke_updated@test.com"}' \
  "$BASE_URL/api/users/$USER_ID")

if [ "$STATUS" -ne 200 ]; then
  echo "FAIL: Update user returned status $STATUS (expected 200)"
  exit 1
fi

if ! grep -q '"username":"smoketest_updated"' response.json; then
  echo "FAIL: Updated user response does not contain correct username"
  exit 1
fi

# 4. Delete the user
echo "4. Deleting user with ID $USER_ID..."
STATUS=$(curl -s -o response.json -w "%{http_code}" \
  -X DELETE \
  "$BASE_URL/api/users/$USER_ID")

if [ "$STATUS" -ne 204 ]; then
  echo "FAIL: Delete user returned status $STATUS (expected 204)"
  exit 1
fi
echo "User deleted successfully."

# 5. Verify deletion
echo "5. Verifying user deletion..."
STATUS=$(curl -s -o /dev/null -w "%{http_code}" "$BASE_URL/api/users/$USER_ID")
if [ "$STATUS" -ne 404 ]; then
  echo "FAIL: Deleted user still exists (returned status $STATUS, expected 404)"
  exit 1
fi

echo "SUCCESS: All smoke tests passed!"
exit 0
