# kedify-agent

![Version: v0.8.5](https://img.shields.io/badge/Version-v0.8.5-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: v0.8.5](https://img.shields.io/badge/AppVersion-v0.8.5-informational?style=flat-square)

Kedify agent - Helm Chart

**Homepage:** <https://github.com/kedify/charts>

## Source Code

* <https://github.com/kedify/agent>
* <https://github.com/kedify/charts>

## Requirements

Kubernetes: `>=v1.23.0-0`

| Repository | Name | Version |
|------------|------|---------|
| https://kedify.github.io/charts | keda | v2.21.1-0 |
| https://kedify.github.io/charts | keda-add-ons-http | v0.11.1-9 |
| https://nvidia.github.io/dcgm-exporter/helm-charts | dcgm-exporter | 4.9.0 |
| oci://ghcr.io/kedify/charts | autoscaling-checks | 0.2.0 |
| oci://ghcr.io/kedify/charts | kedify-observability | 0.0.4 |
| oci://ghcr.io/kedify/charts | kedify-predictor | 0.2.0 |
| oci://ghcr.io/kedify/charts | kpa | 0.3.2 |
| oci://ghcr.io/kedify/charts | otel-add-on | 0.1.7 |

## Insights

Use **Monitored namespaces** in Insights or label a namespace
`insights.kedify.io/scrape=true` for ordinary workload monitoring.
To add CPU throttling and batch collection, set one value.

```yaml
agent:
  insights:
    enabled: true
```

This switch defaults to `false`. It preserves telemetry settings and installs
no exporter. CPU throttling needs existing Pod and Node reads and `get` on
`nodes/proxy`. The chart grants that access with `agent.rbac.readPods` and
either `podResourceProfilesEnabled` or `podResourceAutoscalersEnabled` under
`global.features` or `agent.features`. Without it the Agent collects no
throttling counters.

Batch watches need `agent.rbac.readMetrics` (on by default). Label the Job,
CronJob or ScaledJob Pod template with a work class such as
`insights.kedify.io/batch-input=pages`. Both collectors use the shared Pod
scraper. KEDA resource telemetry is enough. Disabling both KEDA and Kubernetes
resource telemetry stops the scraper. If you manage `KedifyConfiguration`
externally, its telemetry settings apply.

### Monitored namespaces

By default the Agent monitors the release namespace and namespaces selected
in the Dashboard. To limit workload metrics to an exact list, use

```yaml
agent:
  insights:
    enabled: true
    namespaces: [orders, billing]
```

The list replaces label discovery for ordinary workload metrics too, even
when `enabled` is false. Omit it to use labels. An empty list is invalid.
Control-plane and cluster metrics keep their existing scope.

With metrics reads enabled, the switch grants `get` on CronJobs for owner
checks. A fixed list uses the existing metrics bindings in the selected
namespaces and the release namespace. Check other subjects bound to
`can-read-metrics`. Label discovery and all-namespace mode use cluster-wide
access. With `agent.rbac.create=false`, supply permissions yourself.

**Deprecated settings.** For a fixed scope, replace `agent.metricsWatchNamespace`
and both `recommendationsForLabeledNamespaces` flags with the list above.
Remove the old CSV before setting the list. Without the list, the old settings
still apply. Kubernetes resource telemetry is required for the CSV to select
workloads. Both flags default to true. Set both to false to prevent labeled
namespaces from being added to the CSV. With Kubernetes resource telemetry
on, both flags off and an empty CSV, the Agent monitors **all namespaces**.
Keep the legacy settings for mixed or all-namespace collection until
[migration is available](https://github.com/kedify/charts/issues/706).

### Optional GPU and JVM sources

These work independently of `agent.insights.enabled`. Use trusted Services
in `namespace/service:port` format. Clear an address to stop using it.

- For NVIDIA, set `agent.insights.gpu.existingService`, for example
  `gpu-operator/nvidia-dcgm-exporter:9400`. Enable Pod UID labels on the exporter.
- For AMD, set `agent.insights.gpu.amdExistingService`. Enable `POD_UUID` and
  `GPU_UUID`. AMD exporter v1.5.1 also needs a nonempty `GPUConfig.ExtraPodLabels`
  map and cluster-wide Pod list and watch access for its own service account.
- For JVM or supplemental GPU metrics, set `agent.insights.prometheusService`
  to a Prometheus Service serving [normalized recording rules](https://github.com/kedify/examples/tree/main/test-data/insights-step6)
  over `/federate`.

For clusters without an NVIDIA exporter, install one with
`dcgm-exporter.enabled=true` and leave `existingService` empty. The Agent
uses its Service automatically. Set this value to `false` to remove it.
The exporter needs GPU drivers, the kubelet pod-resources mount and Pod reads.
A node selector must also match the default GPU affinity. To target a custom
GPU pool instead, set `dcgm-exporter.affinity=null` and supply a selector such
as `dcgm-exporter.nodeSelector.pool=gpu`. Preserve both MIG entries when
overriding `dcgm-exporter.extraEnv`.

Direct GPU discovery requires a Service selector and reachable exporter Pod IPs.
Default Agent permissions suffice. On restricted installations,
`agent.insights.gpu.createDiscoveryRole=true` grants `get` on the named Service
and `list` on EndpointSlices in each exporter namespace. This requires
`create`, `readServices` and `readPods` under `agent.rbac`.

**Versions and upgrades.** Agent v0.8.5 reads the CPU flag but lacks the
complete counter scan fix. Batch watches with default telemetry and exact
namespace selection require [Agent #747](https://github.com/kedify/agent/pull/747).
GPU and JVM collection also require a newer Agent.
Use `helm upgrade --reset-then-reuse-values` to load new chart defaults while
keeping explicit overrides. Plain `--reuse-values` can omit the exporter
defaults and stop the upgrade.

## Optional KPA installation

Set `kpa.enabled=true` to install the Kedify Pod Autoscaler controller and CRD
with the Agent chart. The bundled KPA chart declares its supported Kubernetes
versions in its `kubeVersion` field. KPA installation is independent from
multicluster mode.

For dedicated multicluster reconciliation, enable KPA and the dedicated mode:

```yaml
global:
  features:
    multicluster:
      enabled: true
      type: dedicated
keda:
  enabled: true
kpa:
  enabled: true
```

Enable `global.features.kedifyPodAutoscalerEnabled=true` separately when the
Agent should collect KPA resource metrics and discover KPA metrics endpoints.
For an ordinary single-cluster bundled KEDA installation, enable KPA support
with `keda.kedify.kpa.enabled=true`.

Existing separate KPA installations can keep `kpa.enabled=false`.

The bundled KPA resolves the bundled KEDA endpoint in the Helm release
namespace. Override `kpa.keda.metricsAddress`, `kpa.keda.metricsAuthority`, or
`kpa.keda.certificateSecret` only when connecting KPA to a differently named
or separately installed KEDA operator. Inspect the remaining controller
settings with `helm show values oci://ghcr.io/kedify/charts/kpa`.

Dedicated mode enables KEDA/KPA remote reconciliation and selects KPA as
KEDA's default autoscaling class. The default distributed mode uses the
Agent's DistributedScaledObject/DistributedScaledJob controllers and does not
install KPA unless `kpa.enabled=true`. An explicitly enabled KPA remains in
single-cluster mode with the distributed workflow.

## Values

Prefer `global.features` when this chart installs KEDA/KPA so settings are
shared with the bundled controllers. `agent.features` configures only the
Agent; dedicated multicluster mode requires the global settings.

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| global.features.argoRolloutsEnabled | bool | `false` | Enable Argo Rollout targets for Pod Resource Profiles and Pod Resource Autoscalers by granting read-only Rollout RBAC. |
| global.features.multicluster | object | `{"enabled":false,"type":"distributed","vClusterDiscoveryEnabled":false}` | Enable multicluster scaling |
| global.features.multicluster.type | string | `"distributed"` | Scaling model, either "distributed" or "dedicated". Distributed spreads global DSO/DSJ demand across clusters; Dedicated scales each registered cluster separately through KEDA/KPA. |
| global.features.multicluster.vClusterDiscoveryEnabled | bool | `false` | Discover shared-node vClusters, install the live KEDA/KPA CRDs, and materialize ClusterRegistrations from native kubeconfig Secrets. Grants cluster-wide read access to Secrets and Services and read-only access to the required source CRDs. |
| global.features.distributedScaledObjectsEnabled | bool | `false` | Deprecated: use multicluster.enabled. Enables only the DistributedScaledObject controller during the compatibility period. |
| global.features.distributedScaledJobsEnabled | bool | `false` | Deprecated: use multicluster.enabled. Enables only the DistributedScaledJob controller and KEDA raw metrics gRPC during the compatibility period. |
| global.features.recommendationsForLabeledNamespaces | bool | `true` | Deprecated. Use agent.insights.namespaces for a fixed list or leave namespace selection to the Dashboard. |
| global.features.kedifyPodAutoscalerEnabled | bool | `false` | Enable resource metrics collection and Prometheus endpoint discovery for Kedify Pod Autoscaler (KPA). KPA can be installed separately; leave disabled when its CRD/controller is not present |
| agent.sharding | object | `{"pools":[]}` | Label-shard pools assigned by this Agent. Requires multitenant KEDA and KPA features. Each tenantRef names a separately installed, selector-capable tenant KEDA/KPA pair; the bundled KEDA dependency remains the ordinary, unsharded default installation. Pools are additions-only after enrollment; create them before adding SO/SJ resources. |
| agent.sharding.pools | list | `[]` | Label-shard pools rendered in the Agent namespace as `kedify-agent-sharding` with a `pools.yaml` entry. Each pool has a name, explicit disjoint namespaces, optional `Rendezvous` or `LoadAware` strategy and `keyLabel`, and shards with unique `id` and `tenantRef` (`namespace/release`). Requires multi-tenant KEDA and KPA features. Create pools before adding SO/SJ resources; the Agent owns the enrollment annotation. |
| agent.agentStateSecret | object | `{"enabled":false,"name":"kedify-agent-state"}` | Opt-in: keep data the agent writes at runtime (`agent_id`) in a separate Secret that this chart creates empty. The agent then never writes to the 'kedify-agent' credentials Secret, so that Secret can be fully owned by GitOps or SealedSecrets. Exclude the state Secret from such tooling; if its data is wiped, the agent registers again. |
| agent.metricsWatchNamespace | string | `""` | Deprecated. For a fixed scope, replace this CSV and both recommendationsForLabeledNamespaces settings with agent.insights.namespaces. |
| agent.insights.enabled | bool | `false` | Add CPU throttling and batch collection to workload monitoring. Works with default telemetry. |
| agent.insights.namespaces | list | `nil` | Limit workload metrics to these namespaces, even when enabled is false. Omit for Dashboard enrollment. Example [orders, billing]. |
| agent.insights.prometheusService | string | `""` | Trusted Prometheus Service for JVM and GPU metrics (namespace/service:port). |
| agent.insights.gpu.existingService | string | `""` | Existing NVIDIA DCGM Exporter Service (namespace/service:port). Leave empty when dcgm-exporter.enabled is true. |
| agent.insights.gpu.amdExistingService | string | `""` | Existing AMD Device Metrics Exporter Service (namespace/service:port). |
| agent.insights.gpu.createDiscoveryRole | bool | `false` | Grant the Agent discovery access in each exporter namespace on restricted installations. |
| agent.features.argoRolloutsEnabled | bool | `false` | Enable Argo Rollout targets for Pod Resource Profiles and Pod Resource Autoscalers by granting read-only Rollout RBAC. |
| agent.features.multicluster | object | `{"enabled":false,"vClusterDiscoveryEnabled":false}` | Enable distributed multicluster scaling (DSO/DSJ). Prefer global.features.multicluster when this chart installs KEDA/KPA. Dedicated mode requires the global settings. |
| agent.features.multicluster.vClusterDiscoveryEnabled | bool | `false` | Discover shared-node vClusters, install the live KEDA/KPA CRDs, and materialize ClusterRegistrations from native kubeconfig Secrets. Grants cluster-wide read access to Secrets and Services and read-only access to the required source CRDs. |
| agent.features.distributedScaledObjectsEnabled | bool | `false` | Deprecated: use multicluster.enabled. Enables only the DistributedScaledObject controller during the compatibility period. |
| agent.features.distributedScaledJobsEnabled | bool | `false` | Deprecated: use multicluster.enabled. Enables only the DistributedScaledJob controller during the compatibility period. |
| agent.features.scaleAdaptersEnabled | bool | `false` | Enable the ScaleAdapter controller that bridges HPA/KEDA to resources with an incomplete /scale subresource (e.g. Agones Fleet), or without one at all (spec.desiredReplicasPath). The agent additionally needs RBAC via agent.extraRbacRules: get + update on the target kinds' /scale subresource, or get, list, watch + update on the whole resource for targets adapted through replica field paths. |
| agent.features.recommendationsForLabeledNamespaces | bool | `true` | Deprecated. Use agent.insights.namespaces for a fixed list or leave namespace selection to the Dashboard. |
| agent.features.kedifyPodAutoscalerEnabled | bool | `false` | Enable resource metrics collection and Prometheus endpoint discovery for Kedify Pod Autoscaler (KPA). KPA can be installed separately; leave disabled when its CRD/controller is not present |
| agent.multicluster.localCluster.enabled | bool | `false` | Register the management cluster through a ClusterRegistration. The Agent materializes and rotates its self-contained kubeconfig Secret. The registration can be consumed by dedicated KEDA/KPA mode or the existing Agent DSO/DSJ workflow and grants the Agent identity the required local scaling permissions. |
| agent.multicluster.localCluster.name | string | `"multicluster-local"` | Human-readable member-cluster identity. This is also the name of the generated ClusterRegistration and kubeconfig Secret. |
| kpa.enabled | bool | `false` | Install the optional Kedify Pod Autoscaler controller and CRD. The cluster must satisfy the bundled KPA chart’s `kubeVersion` constraint. This controls KPA installation independently from multicluster mode; dedicated mode configures remote reconciliation only when this dependency is enabled. |
| dcgm-exporter.enabled | bool | `false` | Install NVIDIA DCGM Exporter on GPU nodes and connect the Agent to it. Independent of agent.insights.enabled. |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
