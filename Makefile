ENV        ?= dev
AWS_REGION ?= us-west-2
TF_DIR     := terraform/environments/$(ENV)

# IMAGE_TAG (optional) is read from the environment by the scripts;
# by default build-push.sh picks one and deploy-k8s.sh reuses it.
export ENVIRONMENT=$(ENV)
export AWS_REGION

.DEFAULT_GOAL := help
.PHONY: help bootstrap init plan apply build deploy up destroy local-up local-down fmt validate kubeconfig url test test-local

help: ## Show targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

bootstrap: ## One-time: create S3 state bucket + backend.hcl
	./scripts/bootstrap-state.sh

init: ## terraform init with remote backend
	terraform -chdir=$(TF_DIR) init -backend-config=backend.hcl

plan: ## terraform plan
	terraform -chdir=$(TF_DIR) plan -out=tfplan

apply: ## terraform apply the saved plan
	terraform -chdir=$(TF_DIR) apply tfplan

build: ## Build + push all images to ECR
	./scripts/build-push.sh

deploy: ## Deploy workloads to EKS with kustomize
	./scripts/deploy-k8s.sh

up: init plan apply build deploy ## Everything, end to end

kubeconfig: ## Point kubectl at the cluster
	aws eks update-kubeconfig --region $(AWS_REGION) --name ecommerce-$(ENV)

url: ## Print the public app URL
	@kubectl -n ecommerce get ingress ecommerce -o jsonpath='http://{.status.loadBalancer.ingress[0].hostname}{"\n"}'

test: ## End-to-end smoke test against the EKS deployment
	./scripts/smoke-test.sh "$$(kubectl -n ecommerce get ingress ecommerce -o jsonpath='http://{.status.loadBalancer.ingress[0].hostname}')"

test-local: ## End-to-end smoke test against docker compose
	./scripts/smoke-test.sh http://localhost:8080

destroy: ## Tear down workloads + infrastructure
	./scripts/destroy.sh

local-up: ## Run the whole stack locally with docker compose
	docker compose up --build -d && echo "Open http://localhost:8080"

local-down: ## Stop the local stack
	docker compose down -v

fmt: ## terraform fmt
	terraform fmt -recursive terraform

validate: ## terraform validate (no backend)
	terraform -chdir=$(TF_DIR) init -backend=false -input=false >/dev/null && terraform -chdir=$(TF_DIR) validate
