CLUSTER_NAME ?= kind
KIND_CONFIG := kind-config.yaml
KUBECTL := kubectl
KIND := kind
HELM := helm

.PHONY: all create delete reset config get-nodes install-tikv deploy-tikv

all: create install-tikv deploy-tikv apply-load

## Generate kind config (1 control-plane + 5 workers)
config:
	@echo "Generating kind config..."
	@printf "kind: Cluster\napiVersion: kind.x-k8s.io/v1alpha4\nnodes:\n- role: control-plane\n- role: worker\n- role: worker\n- role: worker\n- role: worker\n- role: worker\n" > $(KIND_CONFIG)

## Create cluster
create: config
	@echo "Creating kind cluster: $(CLUSTER_NAME)"
	$(KIND) create cluster --name $(CLUSTER_NAME) --config $(KIND_CONFIG)

## Delete cluster
delete:
	@echo "Deleting cluster: $(CLUSTER_NAME)"
	$(KIND) delete cluster --name $(CLUSTER_NAME)

## Reset cluster
reset: delete create

## Show nodes
get-nodes:
	$(KUBECTL) get nodes

# -----------------------------
# TiKV Operator Installation
# -----------------------------
install-tikv:
	@echo "Ensuring Helm repo exists..."
	@if ! $(HELM) repo list | grep -q "^pingcap"; then \
		echo "Adding pingcap repo..."; \
		$(HELM) repo add pingcap https://charts.pingcap.org/; \
	else \
		echo "pingcap repo already exists"; \
	fi

	@echo "Updating Helm repos..."
	$(HELM) repo update

	@echo "Creating namespace..."
	-$(KUBECTL) create namespace tidb-operator

	@echo "Install CRDs..."
	-$(KUBECTL) create -f https://raw.githubusercontent.com/pingcap/tidb-operator/v1.6.5/manifests/crd.yaml

	@echo "Installing TiKV Operator (with CRDs)..."
	@if ! $(HELM) list -n tidb-operator | grep -q "tidb-operator"; then \
		$(HELM) install tidb-operator pingcap/tidb-operator \
			--namespace tidb-operator \
			--set installCRDs=true; \
	else \
		echo "tidb-operator already installed, upgrading..."; \
		$(HELM) upgrade tidb-operator pingcap/tidb-operator \
			--namespace tidb-operator \
			--set installCRDs=true; \
	fi

	@echo "Waiting for operator pods..."
	$(KUBECTL) wait --for=condition=Ready pods \
		--all -n tidb-operator --timeout=180s

# -----------------------------
# Optional: Deploy TiKV cluster
# -----------------------------

deploy-tikv:
	@echo "Deploying TiKV cluster..."
	$(KUBECTL) apply -f tikv-cluster.yaml

	@echo "Waiting for TiKV cluster..."
	$(KUBECTL) wait --for=condition=Ready \
		tidbcluster/basic --timeout=600s

# -----------------------------
# Apply load
# -----------------------------
apply-load:
	$(KUBECTL) apply -f load-gen.yaml
