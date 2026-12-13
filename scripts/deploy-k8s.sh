#!/usr/bin/env bash
# Renders the kustomize overlay with ECR image refs and applies it to EKS.
source "$(dirname "$0")/common.sh"
require aws kubectl

if [ -z "${IMAGE_TAG:-}" ]; then
  [ -f "$TAG_FILE" ] || die "No IMAGE_TAG set and no ${TAG_FILE}; run scripts/build-push.sh first"
  IMAGE_TAG="$(cat "$TAG_FILE")"
fi
REGISTRY="$(registry)"

log "Updating kubeconfig for ${CLUSTER_NAME}"
aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$AWS_REGION" >/dev/null

GEN_DIR="${ROOT_DIR}/k8s/.generated"
mkdir -p "$GEN_DIR"
{
  echo "apiVersion: kustomize.config.k8s.io/v1beta1"
  echo "kind: Kustomization"
  echo "resources:"
  echo "  - ../overlays/${ENVIRONMENT}"
  echo "images:"
  for svc in "${SERVICES[@]}"; do
    echo "  - name: ${svc}"
    echo "    newName: ${REGISTRY}/${PROJECT}/${svc}"
    echo "    newTag: \"${IMAGE_TAG}\""
  done
} > "${GEN_DIR}/kustomization.yaml"

log "Applying manifests (tag ${IMAGE_TAG})"
kubectl apply -k "$GEN_DIR"

for svc in "${SERVICES[@]}"; do
  kubectl -n "$NAMESPACE" rollout status "deployment/${svc}" --timeout=300s
done

log "Waiting for ALB address..."
for _ in $(seq 1 60); do
  host="$(kubectl -n "$NAMESPACE" get ingress ecommerce -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
  if [ -n "$host" ]; then
    log "App URL: http://${host}  (DNS can take 1-3 minutes to propagate)"
    exit 0
  fi
  sleep 5
done
die "Ingress has no address yet; check: kubectl -n ${NAMESPACE} describe ingress ecommerce"
