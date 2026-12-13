#!/usr/bin/env bash
# Tears everything down in the right order. The ALB is created by an in-cluster
# controller (not Terraform), so the Ingress must be deleted first - otherwise the
# ALB and its ENIs keep the VPC alive and `terraform destroy` hangs.
source "$(dirname "$0")/common.sh"
require aws kubectl terraform

if aws eks describe-cluster --name "$CLUSTER_NAME" >/dev/null 2>&1; then
  aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$AWS_REGION" >/dev/null
  log "Deleting Ingress (removes the ALB)"
  kubectl -n "$NAMESPACE" delete ingress ecommerce --ignore-not-found --wait=true --timeout=5m
  log "Deleting workloads"
  kubectl -n "$NAMESPACE" delete deploy,svc,hpa,pdb,networkpolicy --all --ignore-not-found
fi

log "Destroying infrastructure"
terraform -chdir="$TF_DIR" destroy -input=false
log "Done. The state bucket (terraform/bootstrap) is kept on purpose."
