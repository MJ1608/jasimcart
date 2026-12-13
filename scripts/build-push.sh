#!/usr/bin/env bash
# Builds every microservice image for linux/amd64 and pushes it to ECR.
source "$(dirname "$0")/common.sh"
require aws docker

IMAGE_TAG="${IMAGE_TAG:-$(default_image_tag)}"
REGISTRY="$(registry)"

log "Logging in to ${REGISTRY}"
aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"

for svc in "${SERVICES[@]}"; do
  image="${REGISTRY}/${PROJECT}/${svc}:${IMAGE_TAG}"
  log "Building ${image}"
  # EKS nodes are x86_64; --platform keeps Apple Silicon builds compatible
  docker buildx build --platform linux/amd64 --provenance=false \
    -t "$image" --push "${ROOT_DIR}/services/${svc}"
done

mkdir -p "$(dirname "$TAG_FILE")"
echo "$IMAGE_TAG" > "$TAG_FILE"
log "Pushed tag ${IMAGE_TAG} (saved to .build/image-tag)"
