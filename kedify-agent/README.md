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
| oci://ghcr.io/kedify/charts | otel-add-on | 0.1.6 |

## JVM and GPU Insights from Prometheus

Set `agent.insights.prometheusService` to an administrator-controlled Prometheus Service, for example `monitoring/prometheus:9090`. Use a DNS namespace and Service name and a numeric port from 1 to 65535. Allow the Agent to reach the Service’s HTTP `/federate` endpoint. The setting is empty by default and requires an Agent build that supports `INSIGHTS_RUNTIME_PROMETHEUS_SERVICE`.

Fresh installations disable Kubernetes resource telemetry. For chart-managed configuration, set `agent.kedifyConfiguration.telemetry.kubernetesResources.disabled=false` and scope `agent.metricsWatchNamespace` to the intended workload namespaces (comma-separated). An empty namespace setting selects all namespaces.

Use an existing JVM exporter. Optionally annotate the Pod template with `insights.kedify.io/jvm-container: <container-name>` so Insights knows to expect JVM evidence during startup or when exporter samples are missing.

Configure recording rules on that Prometheus instance to produce `kedify_insights_runtime_sample` from existing JVM exporters and supplemental GPU sources. Match the rules to your exporter metrics, units, Pod UID, container and workload revision. The Agent queries those normalized samples through the selected Service. Direct GPU exporter selection is independent of federation. [Step 6 recording rule examples](https://github.com/kedify/examples/pull/138)

## GPU Insights from NVIDIA and AMD exporters

GPU collection defaults to off. It requires an Agent build that supports the
selected source, `INSIGHTS_GPU_DCGM_SERVICE` or `INSIGHTS_GPU_AMD_SERVICE`.
The minimum released Agent version is pending.
Check the cluster for an existing exporter, including one managed by NVIDIA GPU
Operator. Reuse its trusted, administrator-controlled Service when available:

```yaml
agent:
  insights:
    gpu:
      existingService: gpu-operator/nvidia-dcgm-exporter:9400
```

For whole AMD GPUs, set `agent.insights.gpu.amdExistingService` to a trusted
AMD Device Metrics Exporter Service, for example `amd-gpu/exporter:5000`.
This enables observations only. An existing AMD exporter can run alongside
an existing or chart-installed NVIDIA exporter. Configure distinct endpoints.
The optional discovery Role grants read access in each exporter's namespace.
Set `POD_UUID` and `GPU_UUID` in `GPUConfig.Labels`. In exporter v1.5.1,
configure a nonempty `GPUConfig.ExtraPodLabels` map to start its Kubernetes
pod watcher. For example, map `workload_app` to `app.kubernetes.io/name`.
Grant the **AMD exporter service account** `list` and `watch` on pods across
all namespaces. Its informer filters requests by `spec.nodeName` but still
uses the cluster-wide pods endpoint, so a single-namespace Role is insufficient.
The exporter exposes `workload_app` on its metrics to all scrape consumers.
The application label may be absent from a pod. Confirm each attributed sample
has a populated `pod_uuid`. Kedify uses the UID and container for attribution
and ignores `workload_app`.
[AMD v1.5.1 watcher configuration](https://github.com/ROCm/device-metrics-exporter/blob/v1.5.1/pkg/exporter/exporter.go#L343-L362) · [Pod informer implementation](https://github.com/ROCm/device-metrics-exporter/blob/v1.5.1/pkg/client/k8s.go#L473-L482)

Export `gpu_gfx_activity`
(percent), `gpu_used_vram` and `gpu_total_vram` (MiB) with the default metric
names. Attribution requires a matching `amd.com/gpu` allocation, pod UID,
container, physical UUID and whole-device partition labels. AMD GPU-hours require
complete activity and used/total VRAM observations for every allocated whole
device on every current worker. Missing capacity or a partitioned device holds
guidance and leaves GPU-hours unknown. The Agent accepts AMD measurements from
its configured direct exporter Service. KEDR can read trusted normalized rows
from its configured Prometheus source. [AMD exporter v1.5.1 configuration](https://github.com/ROCm/device-metrics-exporter/blob/v1.5.1/docs/configuration/configmap.md)

Enable Kedify Kubernetes resource telemetry for the workload namespaces being
monitored. For chart-managed configuration, set
`agent.kedifyConfiguration.telemetry.kubernetesResources.disabled=false`.
Configure the exporter to attach pod UID, container and device
labels to utilization and framebuffer samples. In the NVIDIA 4.9 chart set
`config.sources.kubernetes.pod_uid=true`. Legacy exporters supporting pod UID
require both `DCGM_EXPORTER_KUBERNETES=true` and
`DCGM_EXPORTER_KUBERNETES_ENABLE_POD_UID=true`, plus a service account token
and pod read access. If attribution labels are missing, Insights can display
allocation but holds the device recommendation.

| Gauge | DCGM Exporter 4.9 | Legacy |
| --- | --- | --- |
| Device utilization | `DCGM_FI_DEV_GPU_UTIL_RATIO` (ratio) | `DCGM_FI_DEV_GPU_UTIL` (%) |
| Framebuffer used | `DCGM_FI_DEV_FB_USED_BYTES` | `DCGM_FI_DEV_FB_USED` (MiB) |
| Framebuffer capacity | `DCGM_FI_DEV_FB_CAPACITY_BYTES` | `DCGM_FI_DEV_FB_TOTAL` (MiB) |

For two whole NVIDIA Tesla T4 devices or two A100-SXM4-80GB devices of the
same profile, Insights can propose a one-device canary. A proposal also needs
independent evidence of workload ownership and demand, plus verified capacity.
MIG, shared-device and DRA allocations stay held. If a legacy exporter omits
total framebuffer memory, capacity stays unknown.

The Agent samples up to eight nodes per pass and rotates across eligible nodes.
It holds collection if the trusted Service spans more than 32 EndpointSlices.
For larger fleets, select a smaller exporter pool with a dedicated Service.

Use a Service with a selector for the exporter pods. Those pods must have their
own IPs (`hostNetwork: false`). Allow the Agent to reach the pods' HTTP metrics
port, normally 9400. Restrict changes to the Service, EndpointSlices and exporter
pods to trusted telemetry administrators.

To install one standalone exporter per eligible GPU node on a cluster without
an exporter, set `agent.insights.gpu.installExporter=true` and leave `existingService`
empty. Omit the `dcgm-exporter` key to use the bundled settings. Remove a bare
`dcgm-exporter:` or explicit null entry before opting in, including on first
install. Configure exporter overrides under `dcgm-exporter`. An unreleased draft
used `dcgm-exporter.enabled`; move an intended opt-in to
`agent.insights.gpu.installExporter` when upgrading.

When upgrading an older release, use `helm upgrade <release> <chart>
--reset-then-reuse-values` to load the new chart defaults and reapply stored
custom settings. On older Helm versions, use `--reset-values -f
<complete-release-values.yaml>` with all intended settings. Plain `--reuse-values` from a pre-GPU release
fails without an explicit opt-out because Helm discards the new defaults and
selects the exporter dependency. Explicitly setting
`agent.insights.gpu.installExporter=false` keeps the exporter off on a legacy
upgrade.

The GPU driver and container runtime must already expose devices, and
kubelet pod-resources must be available. Choose an exporter namespace whose
Pod Security admission permits the exporter's kubelet `hostPath` mount. The
chart installs no drivers, GPU Operator or device plugin.

The exporter targets Linux nodes with at least one of these GPU labels:

- NVIDIA `nvidia.com/gpu.present=true`
- [AKS](https://learn.microsoft.com/en-us/azure/aks/use-labels) `kubernetes.azure.com/accelerator=nvidia`
- [GKE](https://docs.cloud.google.com/kubernetes-engine/docs/concepts/gpus) `cloud.google.com/gke-gpu=true`

Managed GPU pools may lack the NVIDIA label. Each affinity term excludes nodes
with either `nvidia.com/gpu.deploy.dcgm-exporter=true` or
`nvidia.com/gpu.deploy.dcgm-exporter-dra=true`. For a custom GPU label, replace
the `nodeSelectorTerms` list and retain both exclusions in every term. Helm
merges `nodeSelector` maps, so an old `nvidia.com/gpu.present` selector also
restricts all affinity terms. Remove the old selector from your release values
and upgrade with `--reset-values -f <complete-release-values.yaml>` to apply
the desired configuration. Setting the old key to YAML `null` can render a
null-valued selector in the exporter DaemonSet.

Check for exporters installed outside the Operator, and narrow the selector to
standalone pools. The default toleration matches `nvidia.com/gpu`. Configure
tolerations and runtime class for your pool. The exporter service account can
read pods for UID attribution. The bundled exporter sets
`NVIDIA_MIG_MONITOR_DEVICES` and `NVIDIA_MIG_CONFIG_DEVICES` to empty strings
for whole-device observation without `SYS_ADMIN`. When overriding the upstream
`extraEnv` list, retain both entries so the runtime can start the exporter.
Direct collection requires neither Prometheus
nor a ServiceMonitor.

The default Agent RBAC includes discovery access. For restricted installations,
grant the Agent `get` on the named Service, `list` on EndpointSlices and `get`
on pods in the exporter namespace. Alternatively set
`agent.insights.gpu.createDiscoveryRole=true` to install this namespaced Role
and binding. This requires `agent.rbac.create`, `readPods` and `readServices`.
The exporter namespace must exist before Helm installs namespaced resources.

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
| global.features.kedifyPodAutoscalerEnabled | bool | `false` | Enable resource metrics collection and Prometheus endpoint discovery for Kedify Pod Autoscaler (KPA). KPA can be installed separately; leave disabled when its CRD/controller is not present |
| agent.sharding | object | `{"pools":[]}` | Label-shard pools assigned by this Agent. Requires multitenant KEDA and KPA features. Each tenantRef names a separately installed, selector-capable tenant KEDA/KPA pair; the bundled KEDA dependency remains the ordinary, unsharded default installation. Pools are additions-only after enrollment; create them before adding SO/SJ resources. |
| agent.sharding.pools | list | `[]` | Label-shard pools rendered in the Agent namespace as `kedify-agent-sharding` with a `pools.yaml` entry. Each pool has a name, explicit disjoint namespaces, optional `Rendezvous` or `LoadAware` strategy and `keyLabel`, and shards with unique `id` and `tenantRef` (`namespace/release`). Requires multi-tenant KEDA and KPA features. Create pools before adding SO/SJ resources; the Agent owns the enrollment annotation. |
| agent.insights.prometheusService | string | `""` | Trusted Prometheus federation Service for normalized JVM and supplemental GPU observations in namespace/service:port format. Empty disables federation. |
| agent.insights.gpu.installExporter | bool | `false` | Install the standalone NVIDIA DCGM exporter for GPU Insights. Mutually exclusive with existingService. |
| agent.insights.gpu.existingService | string | `""` | Trusted existing exporter in namespace/service:port format. Leave empty to disable direct collection or use the bundled exporter. |
| agent.insights.gpu.amdExistingService | string | `""` | Trusted existing AMD Device Metrics Exporter in namespace/service:port format. Enables whole-device observations. |
| agent.insights.gpu.createDiscoveryRole | bool | `false` | Create a discovery Role in the exporter's namespace for restricted Agent installations. Requires agent.rbac.create, readServices and readPods. |
| agent.insights.batch.enabled | bool | `false` | Enable batch Insights collection and get-only CronJob owner lookup when agent.rbac.readMetrics is enabled. |
| agent.insights.cpuThrottling.enabled | bool | `true` | Collect CPU throttling for monitored containers when Kubernetes resource telemetry is active. Uses existing Pod and Node reads and kubelet access (get on nodes/proxy). Enabling collection does not grant additional kubelet permissions. |
| agent.features.argoRolloutsEnabled | bool | `false` | Enable Argo Rollout targets for Pod Resource Profiles and Pod Resource Autoscalers by granting read-only Rollout RBAC. |
| agent.features.multicluster | object | `{"enabled":false,"vClusterDiscoveryEnabled":false}` | Enable distributed multicluster scaling (DSO/DSJ). Prefer global.features.multicluster when this chart installs KEDA/KPA. Dedicated mode requires the global settings. |
| agent.features.multicluster.vClusterDiscoveryEnabled | bool | `false` | Discover shared-node vClusters, install the live KEDA/KPA CRDs, and materialize ClusterRegistrations from native kubeconfig Secrets. Grants cluster-wide read access to Secrets and Services and read-only access to the required source CRDs. |
| agent.features.distributedScaledObjectsEnabled | bool | `false` | Deprecated: use multicluster.enabled. Enables only the DistributedScaledObject controller during the compatibility period. |
| agent.features.distributedScaledJobsEnabled | bool | `false` | Deprecated: use multicluster.enabled. Enables only the DistributedScaledJob controller during the compatibility period. |
| agent.features.scaleAdaptersEnabled | bool | `false` | Enable the ScaleAdapter controller that bridges HPA/KEDA to resources with an incomplete /scale subresource (e.g. Agones Fleet), or without one at all (spec.desiredReplicasPath). The agent additionally needs RBAC via agent.extraRbacRules: get + update on the target kinds' /scale subresource, or get, list, watch + update on the whole resource for targets adapted through replica field paths. |
| agent.features.kedifyPodAutoscalerEnabled | bool | `false` | Enable resource metrics collection and Prometheus endpoint discovery for Kedify Pod Autoscaler (KPA). KPA can be installed separately; leave disabled when its CRD/controller is not present |
| agent.multicluster.localCluster.enabled | bool | `false` | Register the management cluster through a ClusterRegistration. The Agent materializes and rotates its self-contained kubeconfig Secret. The registration can be consumed by dedicated KEDA/KPA mode or the existing Agent DSO/DSJ workflow and grants the Agent identity the required local scaling permissions. |
| agent.multicluster.localCluster.name | string | `"multicluster-local"` | Human-readable member-cluster identity. This is also the name of the generated ClusterRegistration and kubeconfig Secret. |
| kpa.enabled | bool | `false` | Install the optional Kedify Pod Autoscaler controller and CRD. The cluster must satisfy the bundled KPA chart’s `kubeVersion` constraint. This controls KPA installation independently from multicluster mode; dedicated mode configures remote reconciliation only when this dependency is enabled. |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)
