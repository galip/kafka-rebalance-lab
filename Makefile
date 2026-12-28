# One command from nothing to a running lab: make up
# Every step can be run again safely; what already exists is left as it is.

CLUSTER            := rebalance-lab
# Always name the context, so a command can never hit another cluster.
CONTEXT            := kind-$(CLUSTER)
KUBECTL            := kubectl --context $(CONTEXT)
HELM_INSTALL       := helm upgrade --install --kube-context $(CONTEXT) --create-namespace --wait

MONITORING_VERSION := 93.9.0
STRIMZI_VERSION    := 1.4.0
KAFKA_VERSION      := 4.3.1
KAFKA_IMAGE        := quay.io/strimzi/kafka:$(STRIMZI_VERSION)-kafka-$(KAFKA_VERSION)

.DEFAULT_GOAL := help
.PHONY: help up cluster images monitoring strimzi kafka postgres smoke status down
# The steps depend on each other, "make -j" must not run them side by side.
.NOTPARALLEL:

help: ## Show this list
	@grep -E '^[a-z]+:.*##' $(MAKEFILE_LIST) | awk -F ':.*## ' '{printf "  make %-12s %s\n", $$1, $$2}'

up: cluster images monitoring strimzi kafka postgres smoke ## Build the whole lab and check it

cluster: ## Create the kind cluster if it does not exist
	@kind get clusters 2>/dev/null | grep -qx $(CLUSTER) || kind create cluster --config k8s/kind/cluster.yaml
	$(KUBECTL) wait --for=condition=Ready nodes --all --timeout=3m

# The image is large. Without this step each node downloads it at its own
# speed, brokers start minutes apart, and the first one gives up waiting for
# the controller quorum and restarts.
images: ## Download the Kafka image on every worker first
	kind get nodes --name $(CLUSTER) | grep worker | xargs -P 3 -I {} docker exec {} crictl pull $(KAFKA_IMAGE)

monitoring: ## Install Prometheus and Grafana
	$(HELM_INSTALL) monitoring kube-prometheus-stack \
	  --repo https://prometheus-community.github.io/helm-charts \
	  --version $(MONITORING_VERSION) --namespace monitoring \
	  -f k8s/monitoring/kube-prometheus-stack-values.yaml --timeout 10m

strimzi: ## Install the Strimzi operator
	$(HELM_INSTALL) strimzi oci://quay.io/strimzi-helm/strimzi-kafka-operator \
	  --version $(STRIMZI_VERSION) --namespace kafka \
	  -f k8s/strimzi/operator-values.yaml --timeout 5m

kafka: ## Create the Kafka cluster, topic and monitors
	$(KUBECTL) apply -f k8s/kafka/
	$(KUBECTL) wait kafka/lab -n kafka --for=condition=Ready --timeout=10m
	$(KUBECTL) wait kafkatopic/lab.events -n kafka --for=condition=Ready --timeout=2m

postgres: ## Create Postgres and its tables
	$(KUBECTL) apply -f k8s/postgres/namespace.yaml
	$(KUBECTL) apply -f k8s/postgres/
	$(KUBECTL) rollout status statefulset/postgres -n lab --timeout=5m

smoke: ## Check that every part really works
	@CONTEXT=$(CONTEXT) KAFKA_IMAGE=$(KAFKA_IMAGE) bash scripts/smoke-test.sh

status: ## Show all pods of the lab
	@for ns in kafka lab monitoring; do echo "== $$ns"; $(KUBECTL) get pods -n $$ns; done

down: ## Delete the cluster AND all results in it (needs CONFIRM=yes)
	@test "$(CONFIRM)" = "yes" || { echo "This deletes the cluster and all experiment results. Run: make down CONFIRM=yes"; exit 1; }
	kind delete cluster --name $(CLUSTER)
