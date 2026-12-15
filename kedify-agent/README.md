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

For ordinary workload monitoring, use **Monitored namespaces** in Insights
or label a namespace `insights.kedify.io/scrape=true`. No extra Helm values
are needed on a default installation. All `agent.insights` options are off by
default and leave telemetry enrollment unchanged.

**Version support.** The published v0.8.5 chart predates these settings.
This draft pins Agent v0.8.5, which reads the CPU flag but lacks a fix for
incomplete counter evidence. Batch, GPU exporters and Prometheus federation
need a newer Agent. Wait for a compatible release before relying on these
signals. Helm can still install an exporter or grant permissions on an older pin.

### Choose the workload namespaces

KEDA resource telemetry is on by default. Its Pod measurements can include
the installation namespace and monitored namespaces even when Kubernetes
resource telemetry is off. To select a fixed list of application namespaces,
enable Kubernetes resource telemetry and turn off **both** label switches.

```yaml
global:
  features:
    recommendationsForLabeledNamespaces: false
agent:
  features:
    recommendationsForLabeledNamespaces: false
  metricsWatchNamespace: "orders,billing"
  kedifyConfiguration:
    telemetry:
      kubernetesResources:
        disabled: false
```

With Kubernetes resource telemetry enabled, either label switch adds
monitored namespaces to the list. Removing a label cannot exclude an
explicitly listed namespace. Use a comma-separated list without spaces
or empty entries. If the list is empty, the Agent uses monitored namespaces
when label lookup succeeds. With both switches off or if lookup fails, an
empty list can include all namespaces. This scope does not limit all Agent
permissions, control-plane measurements or ordinary Job metrics.

If `agent.createKedifyConfiguration=false`, configure telemetry in the existing
`KedifyConfiguration` under `spec.kedaInstallations[].telemetry`. To stop the
shared Pod scraper, set `disabled: true` on both `kedaResources` and
`kubernetesResources` there or in `agent.kedifyConfiguration.telemetry`.
This also stops KEDA resource measurements.

### Optional measurements

| To collect | Set | Prerequisites |
| --- | --- | --- |
| CPU throttling | `agent.insights.cpuThrottling.enabled=true` | Existing Pod and Node reads and `get` on `nodes/proxy`. This adds kubelet requests and grants no extra access. Missing counters can hold CPU limit changes. |
| Job, CronJob and ScaledJob executions | `agent.insights.batch.enabled=true` | Enable Kubernetes resource telemetry and keep `agent.rbac.readMetrics=true` (default). Label the Pod template with a non-sensitive work class such as `insights.kedify.io/batch-input=pages`. |

Set either option to `false` to stop that collector. Batch watches Jobs in
scope and filters the Pod watch by label. The batch option with metrics reads
also grants `get` on CronJobs for owner checks. In the fixed-list example the
existing `can-read-metrics` RoleBindings cover both listed namespaces and the
release namespace. Review any extra bindings to that ClusterRole before
upgrading. With label discovery or all namespaces, the grant is cluster-wide.
With `agent.rbac.create=false`, provide the read in the selected scope yourself.

### JVM and GPU Insights from Prometheus

Set `agent.insights.prometheusService` to a trusted in-cluster Prometheus Service
such as `monitoring/prometheus:9090`. Use `namespace/service:port` with a port
from 1 to 65535. Allow HTTP access to `/federate`. Clear the address to stop
federation. This setting adds no RBAC and installs no Prometheus server.

Use an existing JVM exporter. Optionally annotate the Pod template with
`insights.kedify.io/jvm-container: <container-name>` so Insights can identify
missing JVM evidence. Configure Prometheus recording rules to produce
`kedify_insights_runtime_sample` for JVM or supplemental GPU metrics. Match the
units, Pod UID, container and workload revision to your exporter.
[Recording rule examples](https://github.com/kedify/examples/tree/main/test-data/insights-step6)

### GPU Insights from NVIDIA and AMD exporters

Direct collection is independent of federation. Reuse an existing trusted
exporter, including one managed by NVIDIA GPU Operator. For example, add just
the Service address to an already monitored installation.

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
install. Configure exporter overrides under `dcgm-exporter`. To turn off direct
collection, clear both Service addresses and set `installExporter` and
`createDiscoveryRole` to `false`. This also removes a chart-installed exporter.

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
Direct collection requires neither Prometheus nor a ServiceMonitor.

The default Agent RBAC includes discovery access. If you have disabled
`agent.rbac.ingressAutoWire`, check the Agent's existing permissions. It needs
`get` on the named Service, `list` on EndpointSlices and `get` on Pods in the
exporter namespace. Alternatively set
`agent.insights.gpu.createDiscoveryRole=true` to install this namespaced Role
and binding. This requires `agent.rbac.create`, `readPods` and `readServices`.
The exporter namespace must exist before Helm installs namespaced resources.

### Upgrading from an older chart

Use `helm upgrade <release> <chart> --reset-then-reuse-values` to pick up the
new defaults and reapply stored overrides. On older Helm versions use
`--reset-values -f <complete-release-values.yaml>` with all intended settings.
Plain `--reuse-values` from a pre-GPU release drops the exporter defaults.
Helm then selects the dependency even without an opt-in, so the chart stops
the upgrade. To keep the exporter off with that option, pass
`--set agent.insights.gpu.installExporter=false`.

For users of an earlier preview, `--reuse-values` can retain its default-on
CPU setting. Set `agent.insights.cpuThrottling.enabled=false` to opt out.
Move any old `agent.metricsCPUThrottlingEnabled` override to the new key.
An old `false` still takes precedence while present. Move an intentional
`dcgm-exporter.enabled` opt-in to `agent.insights.gpu.installExporter`.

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
| agent.agentStateSecret | object | `{"enabled":false,"name":"kedify-agent-state"}` | Opt-in: keep data the agent writes at runtime (`agent_id`) in a separate Secret that this chart creates empty. The agent then never writes to the 'kedify-agent' credentials Secret, so that Secret can be fully owned by GitOps or SealedSecrets. Exclude the state Secret from such tooling; if its data is wiped, the agent registers again. |
| agent.kedifyConfiguration.telemetry.kubernetesResources.disabled | bool | `true` | Set to false for Kubernetes resource telemetry, including batch watches. KEDA resource telemetry runs separately. |
| agent.metricsWatchNamespace | string | `""` | Comma-separated workload namespaces without spaces. Label discovery adds monitored namespaces by default. With both recommendationsForLabeledNamespaces switches off, an empty list selects all. |
| agent.insights.cpuThrottling.enabled | bool | `false` | Collect CPU throttling during Pod measurements. Requires existing Pod and Node reads and get on nodes/proxy. |
| agent.insights.batch.enabled | bool | `false` | Watch opted-in batch executions with Kubernetes resource telemetry and agent.rbac.readMetrics. Adds get on CronJobs for owner verification. |
| agent.insights.prometheusService | string | `""` | Trusted Prometheus federation Service for normalized JVM and supplemental GPU observations in namespace/service:port format. Empty disables federation. |
| agent.insights.gpu.existingService | string | `""` | Trusted NVIDIA DCGM Exporter Service in namespace/service:port format. Leave empty when installing the exporter. |
| agent.insights.gpu.amdExistingService | string | `""` | Trusted AMD Device Metrics Exporter Service in namespace/service:port format for whole-device observations. |
| agent.insights.gpu.installExporter | bool | `false` | Install the standalone NVIDIA DCGM exporter instead of using existingService. |
| agent.insights.gpu.createDiscoveryRole | bool | `false` | Grant discovery in each exporter namespace for restricted installations. Requires agent.rbac.create, readServices and readPods. |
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
