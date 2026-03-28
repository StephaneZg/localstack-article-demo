#!/bin/bash
# API Gateway v2 setup — HTTP API with JWT authorizer and proxy routes.
# Reads Cognito IDs from the env file written by 01-setup-auth.sh.
#
# Service hostnames default to Docker Compose service names.
# Override via environment variables if your setup differs.
set -euo pipefail

# Configuration

readonly APP_NAME="myapp"
readonly API_NAME="${APP_NAME}-local"
readonly COGNITO_ENV_FILE="/tmp/${APP_NAME}-cognito.env"
readonly LOCALSTACK_ENDPOINT="http://localhost:4566"

readonly MYSERVICE_HOST="${MYSERVICE_HOST:-my-service:8001}"

readonly ALLOW_ORIGINS='["http://localhost:3000","http://localhost:5173"]'
readonly ALLOW_METHODS='["GET","POST","PUT","DELETE","PATCH","OPTIONS"]'
readonly ALLOW_HEADERS='["Content-Type","Authorization","X-User-Id","X-User-Role","X-Participant-Token"]'

# Helpers

log()  { echo "==> [${APP_NAME}] $*"; }
info() { echo "    $*"; }

create_integration() {
  local api_id="$1" host="$2" uri="$3"
  awslocal apigatewayv2 create-integration \
    --api-id "$api_id" \
    --integration-type HTTP_PROXY \
    --integration-method ANY \
    --integration-uri "http://${host}${uri}" \
    --payload-format-version '1.0' \
    --query 'IntegrationId' --output text
}

create_route() {
  local api_id="$1" method="$2" route_key="$3" auth="$4" int_id="$5"
  if [[ "$auth" == "JWT" ]]; then
    awslocal apigatewayv2 create-route \
      --api-id "$api_id" \
      --route-key "${method} ${route_key}" \
      --authorization-type JWT \
      --authorizer-id "$AUTHORIZER_ID" \
      --target "integrations/${int_id}" > /dev/null
  else
    awslocal apigatewayv2 create-route \
      --api-id "$api_id" \
      --route-key "${method} ${route_key}" \
      --authorization-type NONE \
      --target "integrations/${int_id}" > /dev/null
  fi
}

add_proxy_route() {
  local method="$1" prefix="$2" host="$3" auth="$4"
  local int_id
  int_id=$(create_integration "$API_ID" "$host" "${prefix}/{proxy}")
  create_route "$API_ID" "$method" "${prefix}/{proxy+}" "$auth" "$int_id"
}

add_exact_route() {
  local method="$1" prefix="$2" host="$3" auth="$4"
  local int_id
  int_id=$(create_integration "$API_ID" "$host" "$prefix")
  create_route "$API_ID" "$method" "$prefix" "$auth" "$int_id"
}

# Skip if already initialized

log "Setting up API Gateway..."

EXISTING_API_ID=$(awslocal apigatewayv2 get-apis \
  --query "Items[?Name=='${API_NAME}'].ApiId" --output text 2>/dev/null || true)

if [[ -n "$EXISTING_API_ID" ]]; then
  log "API Gateway already exists ($EXISTING_API_ID), skipping."
  exit 0
fi

# Load Cognito IDs from 01-setup-auth.sh

if [[ ! -f "$COGNITO_ENV_FILE" ]]; then
  echo "ERROR: $COGNITO_ENV_FILE not found — did 01-setup-auth.sh run first?"
  exit 1
fi
# shellcheck source=/dev/null
source "$COGNITO_ENV_FILE"

# Create HTTP API

API_ID=$(awslocal apigatewayv2 create-api \
  --name "$API_NAME" \
  --protocol-type HTTP \
  --cors-configuration \
    AllowOrigins="${ALLOW_ORIGINS}",AllowMethods="${ALLOW_METHODS}",AllowHeaders="${ALLOW_HEADERS}",AllowCredentials=true \
  --query 'ApiId' --output text)

info "HTTP API: $API_ID"

# Attach JWT authorizer using Cognito

AUTHORIZER_ID=$(awslocal apigatewayv2 create-authorizer \
  --api-id "$API_ID" \
  --authorizer-type JWT \
  --identity-source '$request.header.Authorization' \
  --name CognitoAuthorizer \
  --jwt-configuration Issuer="${COGNITO_ISSUER}",Audience="${CLIENT_ID}" \
  --query 'AuthorizerId' --output text)

info "JWT Authorizer: $AUTHORIZER_ID"

# Routes to be expose can be added here

for PREFIX in /api/route1 /api/route2 /api/route3 /api/route4; do
  add_proxy_route ANY "$PREFIX" "$MYSERVICE_HOST" JWT
  add_exact_route ANY "$PREFIX" "$MYSERVICE_HOST" JWT
done


# Deploy default stage

awslocal apigatewayv2 create-stage \
  --api-id "$API_ID" \
  --stage-name '$default' \
  --auto-deploy \
  > /dev/null

log "API Gateway ready."
info "URL: ${LOCALSTACK_ENDPOINT}/_aws/execute-api/${API_ID}/\$default"
