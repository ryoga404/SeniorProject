#!/usr/bin/env bash
set -euo pipefail

STACK_NAME="${STACK_NAME:-nexus-db-stack}"
CLUSTER_ID="${CLUSTER_ID:-nexus-aurora-vpc}"
PROFILE="${AWS_PROFILE:-SeniorProject}"
REGION="${AWS_REGION:-ap-southeast-2}"
ALLOW_DEV_EMAIL_LOGIN="${ALLOW_DEV_EMAIL_LOGIN:-true}"
DB_NAME="${DB_NAME:-postgres}"
DB_USER="${DB_USER:-postgres}"
DB_SUBNET_GROUP="${DB_SUBNET_GROUP:-nexus-private-subnets}"
LAMBDA_SG_NAME="${LAMBDA_SG_NAME:-nexus-lambda-sg}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMPLATE_FILE="${ROOT_DIR}/template.yaml"
LAMBDA_DIR="${ROOT_DIR}/lambda"
VENDOR_DIR="${LAMBDA_DIR}/_vendor"

echo "==> Step 1: Checking private Aurora PostgreSQL cluster '${CLUSTER_ID}' in ${REGION}..."
aws rds wait db-cluster-available \
  --profile "${PROFILE}" \
  --region "${REGION}" \
  --db-cluster-identifier "${CLUSTER_ID}"

DB_ENDPOINT="$(aws rds describe-db-clusters --profile "${PROFILE}" --region "${REGION}" \
  --db-cluster-identifier "${CLUSTER_ID}" --query 'DBClusters[0].Endpoint' --output text)"
DB_PORT="$(aws rds describe-db-clusters --profile "${PROFILE}" --region "${REGION}" \
  --db-cluster-identifier "${CLUSTER_ID}" --query 'DBClusters[0].Port' --output text)"
DB_RESOURCE_ID="$(aws rds describe-db-clusters --profile "${PROFILE}" --region "${REGION}" \
  --db-cluster-identifier "${CLUSTER_ID}" --query 'DBClusters[0].DbClusterResourceId' --output text)"
VPC_SUBNET_IDS="${VPC_SUBNET_IDS:-$(aws rds describe-db-subnet-groups --profile "${PROFILE}" --region "${REGION}" \
  --db-subnet-group-name "${DB_SUBNET_GROUP}" \
  --query 'DBSubnetGroups[0].Subnets[*].SubnetIdentifier' --output text | tr '\t' ',')}"
LAMBDA_SG_ID="${LAMBDA_SG_ID:-$(aws ec2 describe-security-groups --profile "${PROFILE}" --region "${REGION}" \
  --filters "Name=group-name,Values=${LAMBDA_SG_NAME}" \
  --query 'SecurityGroups[0].GroupId' --output text)}"
FIRST_SUBNET_ID="${VPC_SUBNET_IDS%%,*}"
VPC_ID="${VPC_ID:-$(aws ec2 describe-subnets --profile "${PROFILE}" --region "${REGION}" \
  --subnet-ids "${FIRST_SUBNET_ID}" \
  --query 'Subnets[0].VpcId' --output text)}"
PRIVATE_RT_IDS="${PRIVATE_RT_IDS:-$(aws ec2 describe-route-tables --profile "${PROFILE}" --region "${REGION}" \
  --filters "Name=association.subnet-id,Values=${VPC_SUBNET_IDS}" \
  --query 'RouteTables[*].RouteTableId' --output text | tr '\t' '\n' | sort -u | paste -sd, -)}"
if [[ -z "${PRIVATE_RT_IDS}" || "${PRIVATE_RT_IDS}" == "None" ]]; then
  PRIVATE_RT_IDS="$(aws ec2 describe-route-tables --profile "${PROFILE}" --region "${REGION}" \
    --filters "Name=vpc-id,Values=${VPC_ID}" "Name=association.main,Values=true" \
    --query 'RouteTables[0].RouteTableId' --output text)"
fi
echo "    Endpoint=${DB_ENDPOINT}:${DB_PORT} (ResourceId=${DB_RESOURCE_ID})"
echo "    VpcId=${VPC_ID} VpcSubnetIds=${VPC_SUBNET_IDS} RouteTables=${PRIVATE_RT_IDS} LambdaSG=${LAMBDA_SG_ID}"

echo "==> Step 2: Validating and deploying CloudFormation stack '${STACK_NAME}'..."
STACK_STATUS="$(aws cloudformation describe-stacks --profile "${PROFILE}" --region "${REGION}" \
  --stack-name "${STACK_NAME}" --query 'Stacks[0].StackStatus' --output text 2>/dev/null || echo 'NONE')"
if [[ "${STACK_STATUS}" == "DELETE_IN_PROGRESS" ]]; then
  aws cloudformation wait stack-delete-complete \
    --profile "${PROFILE}" \
    --region "${REGION}" \
    --stack-name "${STACK_NAME}"
fi

aws cloudformation validate-template \
  --profile "${PROFILE}" \
  --region "${REGION}" \
  --template-body "file://${TEMPLATE_FILE}" >/dev/null

aws cloudformation deploy \
  --profile "${PROFILE}" \
  --region "${REGION}" \
  --stack-name "${STACK_NAME}" \
  --template-file "${TEMPLATE_FILE}" \
  --capabilities CAPABILITY_IAM \
  --no-fail-on-empty-changeset \
  --parameter-overrides \
    "DbEndpoint=${DB_ENDPOINT}" \
    "DbPort=${DB_PORT}" \
    "DbClusterResourceId=${DB_RESOURCE_ID}" \
    "DbName=${DB_NAME}" \
    "DbUser=${DB_USER}" \
    "VpcSubnetIds=${VPC_SUBNET_IDS}" \
    "LambdaSecurityGroupId=${LAMBDA_SG_ID}" \
    "AllowDevEmailLogin=${ALLOW_DEV_EMAIL_LOGIN}" \
    "VpcId=${VPC_ID}" \
    "PrivateRouteTableIds=${PRIVATE_RT_IDS}"

echo "==> Step 3: Installing pure-Python Lambda dependencies (pg8000)..."
mkdir -p "${VENDOR_DIR}"
if [[ ! -d "${VENDOR_DIR}/pg8000" ]]; then
  python3 -m pip install --quiet --upgrade --target "${VENDOR_DIR}" -r "${LAMBDA_DIR}/requirements.txt"
fi

if [[ -f "${LAMBDA_DIR}/handler.py" ]]; then
  echo "==> Step 4: Packaging and updating Lambda code..."
  LAMBDA_NAME="$(aws cloudformation describe-stacks --profile "${PROFILE}" --region "${REGION}" \
    --stack-name "${STACK_NAME}" \
    --query "Stacks[0].Outputs[?OutputKey=='LambdaFunctionName'].OutputValue" --output text)"
  TMP_DIR="$(mktemp -d -t nexus-lambda-build)"
  TMP_ZIP="${TMP_DIR}.zip"
  trap 'rm -rf "${TMP_DIR}" "${TMP_ZIP}"' EXIT
  cp -R "${VENDOR_DIR}/." "${TMP_DIR}/"
  cp "${LAMBDA_DIR}"/*.py "${TMP_DIR}/"
  cp -R "${LAMBDA_DIR}/routes" "${TMP_DIR}/"
  (
    cd "${TMP_DIR}"
    zip -rq "${TMP_ZIP}" . -x "**/__pycache__/*" "*.pyc"
  )
  aws lambda update-function-code \
    --profile "${PROFILE}" \
    --region "${REGION}" \
    --function-name "${LAMBDA_NAME}" \
    --zip-file "fileb://${TMP_ZIP}" >/dev/null
  aws lambda wait function-updated \
    --profile "${PROFILE}" \
    --region "${REGION}" \
    --function-name "${LAMBDA_NAME}"
  echo "    Lambda '${LAMBDA_NAME}' updated."
fi

if [[ -f "${LAMBDA_DIR}/ws_handler.py" ]]; then
  echo "==> Step 4b: Packaging and updating WebSocket Lambda code..."
  WS_VENDOR_DIR="${LAMBDA_DIR}/_vendor_ws"
  mkdir -p "${WS_VENDOR_DIR}"
  if [[ -f "${LAMBDA_DIR}/ws_requirements.txt" && ! -d "${WS_VENDOR_DIR}/rsa" ]]; then
    python3 -m pip install --quiet --upgrade --target "${WS_VENDOR_DIR}" -r "${LAMBDA_DIR}/ws_requirements.txt"
  fi
  WS_LAMBDA_NAME="$(aws cloudformation describe-stacks --profile "${PROFILE}" --region "${REGION}" \
    --stack-name "${STACK_NAME}" \
    --query "Stacks[0].Outputs[?OutputKey=='CallWsFunctionName'].OutputValue" --output text)"
  WS_TMP_DIR="$(mktemp -d -t nexus-ws-lambda-build)"
  WS_TMP_ZIP="${WS_TMP_DIR}.zip"
  cp -R "${WS_VENDOR_DIR}/." "${WS_TMP_DIR}/" 2>/dev/null || true
  cp "${LAMBDA_DIR}/ws_handler.py" "${WS_TMP_DIR}/"
  cp "${LAMBDA_DIR}/livekit_admin.py" "${WS_TMP_DIR}/"
  cp "${LAMBDA_DIR}/push_dispatcher.py" "${WS_TMP_DIR}/"
  cp "${LAMBDA_DIR}/fcm_sender.py" "${WS_TMP_DIR}/"
  (
    cd "${WS_TMP_DIR}"
    zip -rq "${WS_TMP_ZIP}" . -x "**/__pycache__/*" "*.pyc"
  )
  aws lambda update-function-code \
    --profile "${PROFILE}" \
    --region "${REGION}" \
    --function-name "${WS_LAMBDA_NAME}" \
    --zip-file "fileb://${WS_TMP_ZIP}" >/dev/null
  aws lambda wait function-updated \
    --profile "${PROFILE}" \
    --region "${REGION}" \
    --function-name "${WS_LAMBDA_NAME}"
  rm -rf "${WS_TMP_DIR}" "${WS_TMP_ZIP}"
  echo "    WebSocket Lambda '${WS_LAMBDA_NAME}' updated."
fi

echo "==> Step 5: Syncing /nexus/livekit/config SSM parameter if missing..."
if ! aws ssm get-parameter --profile "${PROFILE}" --region "${REGION}" \
  --name /nexus/livekit/config --query 'Parameter.Name' --output text >/dev/null 2>&1; then
  LAMBDA_NAME="${LAMBDA_NAME:-$(aws cloudformation describe-stacks --profile "${PROFILE}" --region "${REGION}" \
    --stack-name "${STACK_NAME}" \
    --query "Stacks[0].Outputs[?OutputKey=='LambdaFunctionName'].OutputValue" --output text)}"
  LK_TMP_OUT="$(mktemp -t nexus-lk-cfg)"
  aws lambda invoke \
    --profile "${PROFILE}" \
    --region "${REGION}" \
    --function-name "${LAMBDA_NAME}" \
    --cli-binary-format raw-in-base64-out \
    --payload '{"_adminAction":"get_livekit_config"}' \
    "${LK_TMP_OUT}" >/dev/null
  LK_SSM_JSON="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
if d.get("ok") and d.get("url") and d.get("apiKey") and d.get("apiSecret"):
    print(json.dumps({"url": d["url"], "apiKey": d["apiKey"], "apiSecret": d["apiSecret"]}, separators=(",", ":")))
' "${LK_TMP_OUT}")"
  rm -f "${LK_TMP_OUT}"
  if [[ -n "${LK_SSM_JSON}" ]]; then
    LK_SSM_FILE="$(mktemp -t nexus-lk-ssm)"
    printf '%s' "${LK_SSM_JSON}" > "${LK_SSM_FILE}"
    aws ssm put-parameter \
      --profile "${PROFILE}" \
      --region "${REGION}" \
      --name /nexus/livekit/config \
      --type SecureString \
      --overwrite \
      --value "file://${LK_SSM_FILE}" >/dev/null
    rm -f "${LK_SSM_FILE}"
    echo "    Synced /nexus/livekit/config from Aurora app_config."
  else
    echo "    Skipped /nexus/livekit/config sync (not yet set in Aurora app_config)."
  fi
else
  echo "    /nexus/livekit/config already exists."
fi

echo "==> Step 6: Verifying API health endpoint..."
API_URL="$(aws cloudformation describe-stacks --profile "${PROFILE}" --region "${REGION}" \
  --stack-name "${STACK_NAME}" \
  --query "Stacks[0].Outputs[?OutputKey=='ApiEndpoint'].OutputValue" --output text)"
curl -fsS --retry 3 --retry-delay 5 --retry-all-errors "${API_URL}/health" && echo ""

echo "==> Stack outputs:"
aws cloudformation describe-stacks \
  --profile "${PROFILE}" \
  --region "${REGION}" \
  --stack-name "${STACK_NAME}" \
  --query 'Stacks[0].Outputs[*].[OutputKey,OutputValue]' \
  --output table
