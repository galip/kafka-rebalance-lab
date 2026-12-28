#!/usr/bin/env bash
# "Running" only means the process is alive. This checks that each part does
# its job. Run it with "make smoke".
set -u

CONTEXT="${CONTEXT:?run this with: make smoke}"
KAFKA_IMAGE="${KAFKA_IMAGE:?run this with: make smoke}"
PROMETHEUS="${PROMETHEUS:-http://localhost:9090}"
RETRIES="${RETRIES:-18}"
failed=0

check() { # name, command...
  local name="$1"
  shift
  if "$@" >/tmp/rebalance-lab-smoke.log 2>&1; then
    echo "  OK    $name"
  else
    echo "  FAIL  $name"
    sed 's/^/        /' /tmp/rebalance-lab-smoke.log | tail -15
    failed=1
  fi
}

# Writes a unique message and reads the same one back. Runs in its own pod:
# a second JVM inside a broker container would share the broker's memory limit.
kafka_round_trip() {
  kubectl --context "$CONTEXT" run "kafka-smoke-$$" -n kafka --rm -i --quiet \
    --restart=Never --image="$KAFKA_IMAGE" --command -- bash -c '
      server=lab-kafka-bootstrap:9092
      message="smoke-$(date +%s)-$RANDOM"
      echo "$message" | bin/kafka-console-producer.sh --bootstrap-server $server --topic lab.events || exit 1
      bin/kafka-console-consumer.sh --bootstrap-server $server --topic lab.events \
        --group smoke-test --from-beginning --timeout-ms 15000 | grep -qx "$message"' </dev/null
}

postgres_tables() {
  local count
  count=$(kubectl --context "$CONTEXT" exec -n lab postgres-0 -- psql -U lab -d lab -tAc \
    "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public'")
  echo "tables found: $count, expected: 4"
  [ "$count" = "4" ]
}

# 3 brokers + lag exporter + operator. A new target needs a moment to appear.
prometheus_targets() {
  local answer i
  for ((i = 1; i <= RETRIES; i++)); do
    answer=$(curl -sS -G "$PROMETHEUS/api/v1/query" --data-urlencode 'query=sum(up{namespace="kafka"})' 2>&1)
    case "$answer" in *',"5"]'*) return 0 ;; esac
    [ "$i" -lt "$RETRIES" ] && sleep 10
  done
  echo "expected 5 Kafka targets up, last answer: $answer"
  return 1
}

echo "Smoke test"
check "Kafka: write a message and read it back" kafka_round_trip
check "Postgres: 4 tables exist" postgres_tables
check "Prometheus: 5 Kafka targets are up" prometheus_targets

if [ "$failed" -ne 0 ]; then
  echo "Smoke test FAILED"
  exit 1
fi
echo "Smoke test passed"
