#!/usr/bin/env bash
# Creates the S3 remote-state bucket (once) and writes backend.hcl for the env.
source "$(dirname "$0")/common.sh"
require terraform aws

BOOT_DIR="${ROOT_DIR}/terraform/bootstrap"

log "Creating Terraform state bucket in ${AWS_REGION}"
terraform -chdir="$BOOT_DIR" init -input=false
terraform -chdir="$BOOT_DIR" apply -input=false -var "aws_region=${AWS_REGION}" -var "project=${PROJECT}"

BUCKET="$(terraform -chdir="$BOOT_DIR" output -raw state_bucket)"

cat > "${TF_DIR}/backend.hcl" <<EOF
bucket       = "${BUCKET}"
key          = "${PROJECT}/${ENVIRONMENT}/terraform.tfstate"
region       = "${AWS_REGION}"
encrypt      = true
use_lockfile = true
EOF

log "Wrote ${TF_DIR}/backend.hcl"
log "Next: make init && make plan"
