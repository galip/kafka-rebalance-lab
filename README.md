# kafka-rebalance-lab

**Why does a Kafka consumer group freeze during a rolling deploy?**

I'm building this lab to answer that question with measurements instead of opinions.

## The problem

You deploy a new version of a service that consumes from Kafka. Pods restart one by one, which should be safe. But during the deploy, message processing pauses, consumer lag jumps, and some messages get processed twice.

The cause is **rebalancing**. Every time a consumer leaves or joins the group, Kafka has to decide again which consumer reads which partition. While that happens, some or all partitions may not be processed at all.

There are several well-known ways to reduce this. I want to see how much each one actually helps, and what it costs.

## Questions I want to answer

- Where does the pause during a rolling deploy actually come from?
- How much does each of these reduce it?
  - **Eager rebalancing** (the classic default)
  - **Cooperative-sticky** assignment
  - **Static membership**
  - The **new consumer rebalance protocol** (KIP-848, Kafka 4.0+)
- How do Kubernetes deployment settings change the result?
- What is the trade-off of each option? When would I *not* use it?

## How I'll test it

Everything runs on a local Kubernetes cluster, because that's where real deploys happen.

- **Kubernetes:** a multi-node local cluster with [kind](https://kind.sigs.k8s.io/)
- **Kafka:** a 3-broker cluster managed by the [Strimzi](https://strimzi.io/) operator, in KRaft mode
- **Producer:** sends a steady, configurable stream of messages
- **Consumers:** a group of pods doing simulated work on each message
- **Monitoring:** Prometheus and Grafana
- **Rolling deploy:** a real Kubernetes rollout of the consumer pods

The method is simple: **change one thing at a time.**

1. Start from a baseline where Kubernetes settings are correct and stable.
2. Change only the Kafka rebalance strategy, and measure.
3. Then keep the Kafka strategy fixed, change only the Kubernetes settings, and measure.

Every scenario runs several times. Results are reported as median and worst case, never as a single run.

## Running it

You need Docker with 8 CPUs and 12 GB of memory, plus `kind`, `kubectl`, `helm` and `make`.

```bash
make up                  # build everything and run a smoke test
make smoke               # check again at any time
make down CONFIRM=yes    # delete the cluster and all results
```

| What | Where |
|---|---|
| Grafana | http://localhost:3000 (`admin` / `rebalance-lab`) |
| Prometheus | http://localhost:9090 |
| Kafka | `localhost:9092` |
| Postgres | `localhost:15432`, database `lab` (`lab` / `rebalance-lab`) |

All ports are bound to `127.0.0.1`. The passwords protect nothing but synthetic data.

## Scenarios

**Kafka side**
- Eager rebalancing
- Cooperative-sticky assignment
- Static membership
- New consumer rebalance protocol (KIP-848)

**Kubernetes side**
- Graceful vs. forced shutdown
- Termination grace period and `preStop` hook
- Readiness probe: when is a consumer pod really "ready"?
- Rollout speed: `maxSurge` and `maxUnavailable`
- Stable consumer identity: `Deployment` vs. `StatefulSet`

## What I'll measure

- **Partition downtime:** how long each partition stays unprocessed during the deploy
- **Consumer lag:** how far behind the consumers fall, and how fast they recover
- **Duplicate messages:** records processed more than once
- **End-to-end latency:** the time between a message being produced and processed

Why not just measure "how long the rebalance takes"? Because a long rebalance that pauses only two partitions can be better than a short one that pauses all of them. What matters is the impact on processing, not the duration of the protocol.

## Roadmap

- [ ] Concepts: how each rebalance strategy and Kubernetes rollouts work
- [x] Local Kubernetes cluster with Kafka (Strimzi) and monitoring (Prometheus + Grafana)
- [ ] Producer with configurable load
- [ ] Consumer with configurable rebalance and shutdown settings
- [ ] Dashboards for the metrics above
- [ ] Rolling deploy scenarios, Kafka side and Kubernetes side
- [ ] Run all scenarios, repeat each several times, collect results
