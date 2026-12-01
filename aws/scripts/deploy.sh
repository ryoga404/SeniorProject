#!/usr/bin/env bash
set -euo pipefail

STACK_NAME="${STACK_NAME:-nexus-db-stack}"
CLUSTER_ID="${CLUSTER_ID:-nexus-aurora-cluster}"
PROFILE="${AWS_PROFILE:-SeniorProject}"
REGION="${AWS_REGION:-ap-southeast-2}"
ALLOW_DEV_EMAIL_LOGIN="${ALLOW_DEV_EMAIL_LOGIN:-true}"
DB_NAME="${DB_NAME:-postgres}"
DB_USER="${DB_USER:-postgres}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMPLATE_FILE="${ROOT_DIR}/template.yaml"
LAMBDA_DIR="${ROOT_DIR}/lambda"
VENDOR_DIR="${LAMBDA_DIR}/_vendor"

echo "==> Step 1: Ensuring Aurora PostgreSQL Express cluster '${CLUSTER_ID}' exists in ${REGION}..."
if ! aws rds describe-db-clusters --profile "${PROFILE}" --region "${REGION}" \
  --db-cluster-identifier "${CLUSTER_ID}" >/dev/null 2>&1; then
  aws rds create-db-cluster \
    --profile "${PROFILE}" \
    --region "${REGION}" \
    --db-cluster-identifier "${CLUSTER_ID}" \
    --engine aurora-postgresql \
    --with-express-configuration >/dev/null
  echo "    Created Express cluster '${CLUSTER_ID}'."
else
  echo "    Express cluster '${CLUSTER_ID}' already exists."
fi

echo "==> Waiting for Aurora cluster '${CLUSTER_ID}' to become available..."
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
echo "    Endpoint=${DB_ENDPOINT}:${DB_PORT} (ResourceId=${DB_RESOURCE_ID})"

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
    "AllowDevEmailLogin=${ALLOW_DEV_EMAIL_LOGIN}"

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

echo "==> Step 5: Initializing PostgreSQL schema, triggers, and master seeds..."
python3 "${ROOT_DIR}/scripts/init_db.py" \
  --cluster-id "${CLUSTER_ID}" \
  --profile "${PROFILE}" \
  --region "${REGION}" \
  --database "${DB_NAME}" \
  --user "${DB_USER}"

echo "==> Stack outputs:"
aws cloudformation describe-stacks \
  --profile "${PROFILE}" \
  --region "${REGION}" \
  --stack-name "${STACK_NAME}" \
  --query 'Stacks[0].Outputs[*].[OutputKey,OutputValue]' \
  --output table
