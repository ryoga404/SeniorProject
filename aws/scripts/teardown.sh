#!/usr/bin/env bash
set -euo pipefail

STACK_NAME="${STACK_NAME:-nexus-db-stack}"
CLUSTER_ID="${CLUSTER_ID:-nexus-aurora-vpc}"
PROFILE="${AWS_PROFILE:-SeniorProject}"
REGION="${AWS_REGION:-ap-southeast-2}"

echo "==> Emptying S3 media bucket (if stack exists)..."
BUCKET="$(aws cloudformation describe-stacks --profile "${PROFILE}" --region "${REGION}" \
  --stack-name "${STACK_NAME}" \
  --query "Stacks[0].Outputs[?OutputKey=='MediaBucketName'].OutputValue" \
  --output text 2>/dev/null || true)"
if [[ -n "${BUCKET}" && "${BUCKET}" != "None" ]]; then
  aws s3 rm "s3://${BUCKET}" --recursive --profile "${PROFILE}" --region "${REGION}" || true
fi

echo "==> Deleting CloudFormation stack '${STACK_NAME}'..."
aws cloudformation delete-stack \
  --profile "${PROFILE}" \
  --region "${REGION}" \
  --stack-name "${STACK_NAME}"
aws cloudformation wait stack-delete-complete \
  --profile "${PROFILE}" \
  --region "${REGION}" \
  --stack-name "${STACK_NAME}" || true

echo "==> Deleting Aurora Express writer instance and cluster '${CLUSTER_ID}'..."
INSTANCES="$(aws rds describe-db-clusters --profile "${PROFILE}" --region "${REGION}" \
  --db-cluster-identifier "${CLUSTER_ID}" \
  --query 'DBClusters[0].DBClusterMembers[*].DBInstanceIdentifier' \
  --output text 2>/dev/null || true)"
for INST in ${INSTANCES}; do
  aws rds delete-db-instance \
    --profile "${PROFILE}" \
    --region "${REGION}" \
    --db-instance-identifier "${INST}" \
    --skip-final-snapshot >/dev/null || true
done
for INST in ${INSTANCES}; do
  aws rds wait db-instance-deleted \
    --profile "${PROFILE}" \
    --region "${REGION}" \
    --db-instance-identifier "${INST}" || true
done

aws rds delete-db-cluster \
  --profile "${PROFILE}" \
  --region "${REGION}" \
  --db-cluster-identifier "${CLUSTER_ID}" \
  --skip-final-snapshot >/dev/null 2>&1 || true

echo "==> Cleaning up private VPC resources (DB subnet group, security groups, S3 gateway endpoint)..."
aws rds delete-db-subnet-group \
  --profile "${PROFILE}" \
  --region "${REGION}" \
  --db-subnet-group-name "${DB_SUBNET_GROUP:-nexus-private-subnets}" >/dev/null 2>&1 || true

for SG_NAME in nexus-aurora-sg nexus-lambda-sg; do
  SG_ID="$(aws ec2 describe-security-groups --profile "${PROFILE}" --region "${REGION}" \
    --filters "Name=group-name,Values=${SG_NAME}" \
    --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null || true)"
  if [[ -n "${SG_ID}" && "${SG_ID}" != "None" ]]; then
    aws ec2 delete-security-group --profile "${PROFILE}" --region "${REGION}" --group-id "${SG_ID}" >/dev/null 2>&1 || true
  fi
done

VPCE_IDS="$(aws ec2 describe-vpc-endpoints --profile "${PROFILE}" --region "${REGION}" \
  --filters "Name=service-name,Values=com.amazonaws.${REGION}.s3" \
  --query 'VpcEndpoints[*].VpcEndpointId' --output text 2>/dev/null || true)"
if [[ -n "${VPCE_IDS}" && "${VPCE_IDS}" != "None" ]]; then
  aws ec2 delete-vpc-endpoints --profile "${PROFILE}" --region "${REGION}" --vpc-endpoint-ids ${VPCE_IDS} >/dev/null 2>&1 || true
fi

echo "==> Cleanup initiated/completed."
