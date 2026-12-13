#!/usr/bin/env bash
# Shared settings for all scripts. Override any of these via environment variables.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="${PROJECT:-ecommerce}"
ENVIRONMENT="${ENVIRONMENT:-dev}"
AWS_REGION="${AWS_REGION:-us-west-2}"
export AWS_REGION AWS_DEFAULT_REGION="${AWS_REGION}"
CLUSTER_NAME="${CLUSTER_NAME:-${PROJECT}-${ENVIRONMENT}}"
NAMESPACE="${NAMESPACE:-ecommerce}"
TF_DIR="${ROOT_DIR}/terraform/environments/${ENVIRONMENT}"
SERVICES=(frontend product-service cart-service order-service)
TAG_FILE="${ROOT_DIR}/.build/image-tag"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

require() {
  for bin in "$@"; do
    command -v "$bin" >/dev/null 2>&1 || die "'$bin' is required but not installed"
  done
}

aws_account_id() {
  aws sts get-caller-identity --query Account --output text
}

registry() {
  echo "$(aws_account_id).dkr.ecr.${AWS_REGION}.amazonaws.com"
}

# Unique, immutable tag: git SHA when the tree is clean, otherwise a timestamp
default_image_tag() {
  if git -C "$ROOT_DIR" rev-parse --short HEAD >/dev/null 2>&1 \
     && [ -z "$(git -C "$ROOT_DIR" status --porcelain)" ]; then
    git -C "$ROOT_DIR" rev-parse --short HEAD
  else
    date +%Y%m%d-%H%M%S
  fi
}
