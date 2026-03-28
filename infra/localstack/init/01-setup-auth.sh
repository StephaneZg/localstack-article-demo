#!/bin/bash
# Cognito local setup — user pool, app client, and admin group.
set -euo pipefail

# Configuration

readonly APP_NAME="myapp"
readonly ENV_NAME="development"
readonly POOL_NAME="${APP_NAME}-${ENV_NAME}"
readonly CLIENT_NAME="${APP_NAME}-web"
readonly ADMIN_GROUP="admin"
readonly COGNITO_ENV_FILE="/tmp/${APP_NAME}-cognito.env"
readonly LOCALSTACK_HOST="localhost.localstack.cloud:4566"

# Helpers

log()  { echo "==> [${APP_NAME}] $*"; }
info() { echo "    $*"; }

save_cognito_env() {
  cat > "$COGNITO_ENV_FILE" <<EOF
POOL_ID=${POOL_ID}
CLIENT_ID=${CLIENT_ID}
COGNITO_ISSUER=http://${LOCALSTACK_HOST}/${POOL_ID}
EOF
}

# Skip if already initialized

log "Setting up Cognito auth..."

EXISTING_POOL_ID=$(awslocal cognito-idp list-user-pools --max-results 10 \
  --query "UserPools[?Name=='${POOL_NAME}'].Id" --output text 2>/dev/null || true)

if [[ -n "$EXISTING_POOL_ID" ]]; then
  POOL_ID="$EXISTING_POOL_ID"
  CLIENT_ID=$(awslocal cognito-idp list-user-pool-clients \
    --user-pool-id "$POOL_ID" \
    --query "UserPoolClients[?ClientName=='${CLIENT_NAME}'].ClientId" --output text)
  log "Cognito already exists, reusing pool $POOL_ID"
  save_cognito_env
  exit 0
fi

# Create user pool

POOL_ID=$(awslocal cognito-idp create-user-pool \
  --pool-name "$POOL_NAME" \
  --username-attributes email \
  --username-configuration CaseSensitive=false \
  --auto-verified-attributes email \
  --policies '{
    "PasswordPolicy": {
      "MinimumLength": 8,
      "RequireUppercase": true,
      "RequireLowercase": false,
      "RequireNumbers": true,
      "RequireSymbols": true,
      "TemporaryPasswordValidityDays": 7
    }
  }' \
  --schema '[
    {"Name":"email","AttributeDataType":"String","Required":true,"Mutable":true},
    {"Name":"name","AttributeDataType":"String","Required":true,"Mutable":true}
  ]' \
  --account-recovery-setting '{
    "RecoveryMechanisms": [{"Name":"verified_email","Priority":1}]
  }' \
  --mfa-configuration OFF \
  --query 'UserPool.Id' --output text)

info "User Pool:  $POOL_ID"

# Create app client

CLIENT_ID=$(awslocal cognito-idp create-user-pool-client \
  --user-pool-id "$POOL_ID" \
  --client-name "$CLIENT_NAME" \
  --no-generate-secret \
  --explicit-auth-flows ALLOW_USER_SRP_AUTH ALLOW_REFRESH_TOKEN_AUTH \
  --prevent-user-existence-errors ENABLED \
  --token-validity-units '{"AccessToken":"hours","IdToken":"hours","RefreshToken":"days"}' \
  --access-token-validity 1 \
  --id-token-validity 1 \
  --refresh-token-validity 30 \
  --read-attributes email email_verified name \
  --write-attributes email name \
  --query 'UserPoolClient.ClientId' --output text)

info "App Client: $CLIENT_ID"

# Create admin group

awslocal cognito-idp create-group \
  --user-pool-id "$POOL_ID" \
  --group-name "$ADMIN_GROUP" \
  --description "Platform administrators" \
  > /dev/null

info "Admin group: created"

# Save IDs for 02-gateway.sh

save_cognito_env
info "Cognito IDs saved to $COGNITO_ENV_FILE"

log "Cognito ready."
