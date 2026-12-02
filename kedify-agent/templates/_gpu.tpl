{{- define "kedify-agent.gpuService" -}}
{{- $gpu := (get (.Values.agent.insights | default dict) "gpu" | default dict) -}}
{{- $service := $gpu.existingService | default "" -}}
{{- $install := dig "installExporter" false $gpu -}}
{{- if not (kindIs "bool" $install) }}{{ fail "agent.insights.gpu.installExporter must be a boolean" }}{{ end -}}
{{- /* --reuse-values can replace the complete parent defaults with an older release's values.
      Without our GPU dependency tag, the subchart can then load its own upstream defaults. */ -}}
{{- if and (hasKey .Subcharts "dcgm-exporter") (not (hasKey (.Values.tags | default dict) "gpuExporter")) }}
  {{- fail "missing Kedify GPU exporter defaults: upgrade with --reset-then-reuse-values, or --reset-values -f <complete-release-values.yaml>" -}}
{{- end -}}
{{- if and (hasKey .Subcharts "dcgm-exporter") (not $install) }}{{ fail "standalone GPU exporter requires agent.insights.gpu.installExporter=true" }}{{ end -}}
{{- if $install -}}
  {{- if $service }}{{ fail "choose either agent.insights.gpu.existingService or agent.insights.gpu.installExporter" }}{{ end -}}
  {{- $exporter := index .Subcharts "dcgm-exporter" -}}
  {{- if not $exporter.Values.service.enable }}{{ fail "standalone GPU collection requires dcgm-exporter.service.enable" }}{{ end -}}
  {{- $service = printf "%s/%s:%v" (include "dcgm-exporter.namespace" $exporter) (include "dcgm-exporter.fullname" $exporter) $exporter.Values.service.port -}}
{{- end -}}
{{- if $service -}}
  {{- $tail := "([-a-z0-9]{0,61}[a-z0-9])?" -}}
  {{- if not (regexMatch (printf "^[a-z0-9]%s/[a-z]%s:[1-9][0-9]{0,4}$" $tail $tail) $service) }}{{ fail "trusted GPU exporter must use namespace/service:port" }}{{ end -}}
  {{- if gt (atoi (last (splitList ":" $service))) 65535 }}{{ fail "GPU exporter port must be at most 65535" }}{{ end -}}
  {{- $service -}}
{{- else if $gpu.createDiscoveryRole -}}
  {{- fail "GPU discovery RBAC requires a trusted exporter Service" -}}
{{- end -}}
{{- end -}}
