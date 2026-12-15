{{- define "kedify-agent.gpuService" -}}
{{- $gpu := (get (.Values.agent.insights | default dict) "gpu" | default dict) -}}
{{- $service := $gpu.existingService | default "" -}}
{{- $install := dig "installExporter" false $gpu -}}
{{- if not (kindIs "bool" $install) }}{{ fail "agent.insights.gpu.installExporter must be a boolean" }}{{ end -}}
{{- $exporter := index .Subcharts "dcgm-exporter" -}}
{{- with $exporter -}}
  {{- /* A null vendor block or legacy --reuse-values can drop every Kedify subchart default. */ -}}
  {{- if ne (.Values.kedifyDefaultsVersion | default "") "v1" }}{{ fail "missing Kedify GPU exporter defaults. Remove any null dcgm-exporter entry and upgrade with --reset-then-reuse-values. To keep the exporter off with --reuse-values, pass --set agent.insights.gpu.installExporter=false" }}{{ end -}}
  {{- if not $install }}{{ fail "standalone GPU exporter requires agent.insights.gpu.installExporter=true" }}{{ end -}}
{{- end -}}
{{- if $install -}}
  {{- if $service }}{{ fail "choose either agent.insights.gpu.existingService or agent.insights.gpu.installExporter" }}{{ end -}}
  {{- if not $exporter.Values.service.enable }}{{ fail "standalone GPU collection requires dcgm-exporter.service.enable" }}{{ end -}}
  {{- $service = printf "%s/%s:%v" (include "dcgm-exporter.namespace" $exporter) (include "dcgm-exporter.fullname" $exporter) $exporter.Values.service.port -}}
{{- end -}}
{{- if and $service (eq $service ($gpu.amdExistingService | default "")) }}{{ fail "NVIDIA and AMD exporter endpoints must be distinct" }}{{ end -}}
{{- include "kedify-agent.trustedGPUService" $service -}}
{{- end -}}

{{- define "kedify-agent.trustedGPUService" -}}
{{- include "kedify-agent.trustedService" (dict "address" . "setting" "GPU exporter") -}}
{{- end -}}

{{- define "kedify-agent.trustedService" -}}
{{- $setting := .setting -}}
{{- with .address -}}
  {{- $tail := "([-a-z0-9]{0,61}[a-z0-9])?" -}}
  {{- if not (regexMatch (printf "^[a-z0-9]%s/[a-z]%s:[1-9][0-9]{0,4}$" $tail $tail) .) }}{{ fail (printf "%s must use namespace/service:port" $setting) }}{{ end -}}
  {{- if gt (atoi (last (splitList ":" .))) 65535 }}{{ fail (printf "%s port must be at most 65535" $setting) }}{{ end -}}
  {{- . -}}
{{- end -}}
{{- end -}}
