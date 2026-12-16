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

Leave `agent.insights.enabled` unset or `null` to preserve existing monitoring.
Set it to `false` to stop the Agent from collecting Insights metrics in
**all namespaces**, including listed and labeled ones. Namespace labels stay
in place. Operational telemetry and autoscaling continue.

Disabling collection leaves saved results and retention rules unchanged.
The Dashboard can still generate recommendations from stored metrics or
a custom Prometheus server.

CPU throttling needs existing Pod and Node reads and `get` on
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

With default telemetry the Agent monitors the release namespace and namespaces
selected in the Dashboard. To monitor specific application namespaces **plus**
any namespace labeled `insights.kedify.io/scrape=true`, use

```yaml
agent:
  insights:
    enabled: true
    namespaces: [orders, billing]
```

A namespace selected both ways is monitored once. Set
`agent.insights.includeLabeledNamespaces: false` with a nonempty list for
**list-only** monitoring. These settings also apply to ordinary workload
metrics when `enabled` is unset. Control-plane and cluster metrics keep
their existing scope.

**Compatibility.** Both `true` and `false` require [Agent #747](https://github.com/kedify/agent/pull/747).
Agent v0.8.5 ignores the switch and, with default telemetry, the namespace list.

**Permissions.** Label enrollment keeps the chart's default cluster-wide
metrics reads and namespace edits for the Dashboard. List-only mode uses
metrics bindings in the listed namespaces and the release namespace.
With `enabled: true` and metrics reads enabled, the chart also grants `get` on
CronJobs in that scope for owner checks. Check other subjects bound to
`can-read-metrics`. With `agent.rbac.create=false`, supply permissions yourself.

**Migration.** Replace the deprecated `agent.metricsWatchNamespace` CSV and
both `recommendationsForLabeledNamespaces` flags together. For a fixed scope,
set `includeLabeledNamespaces: false` in the same upgrade. For a mixed scope,
review cluster-wide metrics access first. Legacy CSV bindings could leave
labeled namespaces without enough access.

Without the new list, the legacy settings still work. The CSV selects
workloads only with Kubernetes resource telemetry enabled. Both flags default
to true and either enables labels. With that telemetry on, both flags off
and an empty CSV, the Agent monitors **all namespaces**. Keep the legacy
settings for that case until [migration is available](https://github.com/kedify/charts/issues/706).

### Optional GPU and JVM sources

Use trusted Services in `namespace/service:port` format. Clear an address to
stop using that source. These sources work with `enabled: true` or the default.
Setting `enabled: false` stops collection from all of them.

For direct NVIDIA metrics, reuse the DCGM Exporter Service managed by your
GPU Operator if available. Otherwise, [install DCGM Exporter separately](https://docs.nvidia.com/datacenter/dcgm/latest/installation/install-dcgm-exporter.html).
The Agent chart never installs or manages the exporter. Set the Service address
in the Agent values, for example

```yaml
agent:
  insights:
    gpu:
      dcgmService: gpu-operator/nvidia-dcgm-exporter:9400
```

Enable Kubernetes workload mapping and the `pod_uid` label on the exporter.
With [NVIDIA’s Helm chart](https://github.com/NVIDIA/dcgm-exporter/blob/main/deployment/values.yaml) 4.9.0,
set `config.sources.kubernetes.pod_uid=true` on the exporter release.
For exporters configured through [environment variables](https://github.com/NVIDIA/dcgm-exporter/blob/main/pkg/cmd/app.go),
set `DCGM_EXPORTER_KUBERNETES=true` and `DCGM_EXPORTER_KUBERNETES_ENABLE_POD_UID=true`.

Check `/metrics` for one gauge per row with the workload’s Pod UID.

| Signal | Current gauge | Legacy gauge |
| --- | --- | --- |
| GPU utilization | `DCGM_FI_DEV_GPU_UTIL_RATIO` | `DCGM_FI_DEV_GPU_UTIL` |
| Framebuffer used | `DCGM_FI_DEV_FB_USED_BYTES` | `DCGM_FI_DEV_FB_USED` |
| Framebuffer capacity | `DCGM_FI_DEV_FB_CAPACITY_BYTES` | `DCGM_FI_DEV_FB_TOTAL` |

- For AMD, set `agent.insights.gpu.amdService`. Enable `POD_UUID` and
  `GPU_UUID`. AMD exporter v1.5.1 also needs a nonempty `GPUConfig.ExtraPodLabels`
  map and cluster-wide Pod list and watch access for its own service account.
- For JVM or supplemental GPU metrics, set `agent.insights.prometheusService`
  to a Prometheus Service serving [normalized recording rules](https://github.com/kedify/examples/tree/main/test-data/insights-step6)
  over `/federate`.

Direct GPU discovery requires a Service selector and reachable exporter Pod IPs.
Exporter Pods must use their own network addresses (`hostNetwork: false`).
Default Agent permissions suffice. On restricted installations,
`agent.insights.gpu.createDiscoveryRole=true` grants `get` on the named Service
and `list` on EndpointSlices in each exporter namespace. This requires
`create`, `readServices` and `readPods` under `agent.rbac`.

**Upgrades.** Reusing saved values keeps an explicit `false`. To restore the
default, use `helm upgrade --reset-then-reuse-values` with
`--set agent.insights.enabled=null`, or reapply your full values file with
`--reset-values` and omit the switch.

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
KEDA's default autoscaling class. It also defaults the KEDA operator to
20 ScaledObject reconciliation workers (`KEDA_SCALEDOBJECT_CTRL_MAX_RECONCILES`),
remote-member API QPS 20 (`KEDA_MULTICLUSTER_KUBE_API_QPS`), and burst 40
(`KEDA_MULTICLUSTER_KUBE_API_BURST`). Explicit entries in `keda.operator.env`
or `keda.env`, including `valueFrom`, override each default independently.
These limits apply per remote client, not as an aggregate installation budget.
Use a KEDA image supporting these environment variables. KPA retains its
5-worker concurrency and 15-second sync period; explicit KPA settings remain
available. vCluster discovery remains separately opt-in through
`global.features.multicluster.vClusterDiscoveryEnabled=true`; discovery grants
name-restricted CRD get/list/watch access for the five propagated KEDA/KPA CRDs.

 The default distributed mode uses the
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
| global.features.recommendationsForLabeledNamespaces | bool | `true` | Deprecated. Use agent.insights.includeLabeledNamespaces with agent.insights.namespaces. |
| global.features.kedifyPodAutoscalerEnabled | bool | `false` | Enable resource metrics collection and Prometheus endpoint discovery for Kedify Pod Autoscaler (KPA). KPA can be installed separately; leave disabled when its CRD/controller is not present |
| agent.sharding | object | `{"pools":[]}` | Label-shard pools assigned by this Agent. Requires multitenant KEDA and KPA features. Each tenantRef names a separately installed, selector-capable tenant KEDA/KPA pair; the bundled KEDA dependency remains the ordinary, unsharded default installation. Pools are additions-only after enrollment; create them before adding SO/SJ resources. |
| agent.sharding.pools | list | `[]` | Label-shard pools rendered in the Agent namespace as `kedify-agent-sharding` with a `pools.yaml` entry. Each pool has a name, explicit disjoint namespaces, optional `Rendezvous` or `LoadAware` strategy and `keyLabel`, and shards with unique `id` and `tenantRef` (`namespace/release`). Requires multi-tenant KEDA and KPA features. Create pools before adding SO/SJ resources; the Agent owns the enrollment annotation. |
| agent.agentStateSecret | object | `{"enabled":false,"name":"kedify-agent-state"}` | Opt-in: keep data the agent writes at runtime (`agent_id`) in a separate Secret that this chart creates empty. The agent then never writes to the 'kedify-agent' credentials Secret, so that Secret can be fully owned by GitOps or SealedSecrets. Exclude the state Secret from such tooling; if its data is wiped, the agent registers again. |
| agent.metricsWatchNamespace | string | `""` | Deprecated. Use agent.insights.namespaces. To monitor only the listed namespaces, set agent.insights.includeLabeledNamespaces to false. |
| agent.insights.enabled | bool | `nil` | Leave unset for existing monitoring. True adds CPU throttling and batch. False stops Insights collection in all namespaces. Both require Agent #747. |
| agent.insights.namespaces | list | `nil` | Monitor these namespaces, for example [orders, billing]. Requires Agent #747. With default telemetry v0.8.5 ignores the list and monitors the release namespace plus any labeled namespaces when label discovery is on. |
| agent.insights.includeLabeledNamespaces | bool | `true` | Include labeled namespaces alongside the list with cluster-wide metrics reads. Set false with a list for list-only monitoring. |
| agent.insights.prometheusService | string | `""` | Trusted Prometheus Service for JVM and GPU metrics (namespace/service:port). |
| agent.insights.gpu.dcgmService | string | `""` | Existing NVIDIA DCGM Exporter Service (namespace/service:port). Install the exporter separately or reuse the GPU Operator's Service. |
| agent.insights.gpu.amdService | string | `""` | Existing AMD Device Metrics Exporter Service (namespace/service:port). |
| agent.insights.gpu.createDiscoveryRole | bool | `false` | Grant the Agent discovery access in each exporter namespace on restricted installations. |
| agent.features.argoRolloutsEnabled | bool | `false` | Enable Argo Rollout targets for Pod Resource Profiles and Pod Resource Autoscalers by granting read-only Rollout RBAC. |
| agent.features.multicluster | object | `{"enabled":false,"vClusterDiscoveryEnabled":false}` | Enable distributed multicluster scaling (DSO/DSJ). Prefer global.features.multicluster when this chart installs KEDA/KPA. Dedicated mode requires the global settings. |
| agent.features.multicluster.vClusterDiscoveryEnabled | bool | `false` | Discover shared-node vClusters, install the live KEDA/KPA CRDs, and materialize ClusterRegistrations from native kubeconfig Secrets. Grants cluster-wide read access to Secrets and Services and read-only access to the required source CRDs. |
| agent.features.distributedScaledObjectsEnabled | bool | `false` | Deprecated: use multicluster.enabled. Enables only the DistributedScaledObject controller during the compatibility period. |
| agent.features.distributedScaledJobsEnabled | bool | `false` | Deprecated: use multicluster.enabled. Enables only the DistributedScaledJob controller during the compatibility period. |
| agent.features.scaleAdaptersEnabled | bool | `false` | Enable the ScaleAdapter controller that bridges HPA/KEDA to resources with an incomplete /scale subresource (e.g. Agones Fleet), or without one at all (spec.desiredReplicasPath). The agent additionally needs RBAC via agent.extraRbacRules: get + update on the target kinds' /scale subresource, or get, list, watch + update on the whole resource for targets adapted through replica field paths. |
| agent.features.recommendationsForLabeledNamespaces | bool | `true` | Deprecated. Use agent.insights.includeLabeledNamespaces with agent.insights.namespaces. |
| agent.features.kedifyPodAutoscalerEnabled | bool | `false` | Enable resource metrics collection and Prometheus endpoint discovery for Kedify Pod Autoscaler (KPA). KPA can be installed separately; leave disabled when its CRD/controller is not present |
| agent.multicluster.localCluster.enabled | bool | `false` | Register the management cluster through a ClusterRegistration. The Agent materializes and rotates its self-contained kubeconfig Secret. The registration can be consumed by dedicated KEDA/KPA mode or the existing Agent DSO/DSJ workflow and grants the Agent identity the required local scaling permissions. |
| agent.multicluster.localCluster.name | string | `"multicluster-local"` | Human-readable member-cluster identity. This is also the name of the generated ClusterRegistration and kubeconfig Secret. |
| kpa.enabled | bool | `false` | Install the optional Kedify Pod Autoscaler controller and CRD. The cluster must satisfy the bundled KPA chart’s `kubeVersion` constraint. This controls KPA installation independently from multicluster mode; dedicated mode configures remote reconciliation only when this dependency is enabled. |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
