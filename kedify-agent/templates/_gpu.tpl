{{- define "kedify-agent.gpuService" -}}
{{- $gpu := (get (.Values.agent.insights | default dict) "gpu" | default dict) -}}
{{- $service := $gpu.existingService | default "" -}}
{{- with index .Subcharts "dcgm-exporter" -}}
  {{- /* Helm selects a dependency when its condition is missing or not a boolean. */ -}}
  {{- if not (and (kindIs "bool" .Values.enabled) .Values.enabled) -}}
    {{- fail "dcgm-exporter.enabled is missing or not a boolean. Upgrading an older release with --reuse-values can omit it. Use --reset-then-reuse-values or set dcgm-exporter.enabled=false" -}}
  {{- end -}}
  {{- if $service }}{{ fail "choose either agent.insights.gpu.existingService or dcgm-exporter.enabled" }}{{ end -}}
  {{- if not .Values.service.enable }}{{ fail "standalone GPU collection requires dcgm-exporter.service.enable" }}{{ end -}}
  {{- /* Plain --reuse-values can restore upstream defaults, including SYS_ADMIN and no placement constraints. */ -}}
  {{- $selectors := omit (.Values.nodeSelector | default dict) "kubernetes.io/os" -}}
  {{- $required := ((.Values.affinity).nodeAffinity).requiredDuringSchedulingIgnoredDuringExecution -}}
  {{- $caps := ((.Values.securityContext).capabilities).add | default list -}}
  {{- if or (has "SYS_ADMIN" $caps) (not (or $selectors $required)) -}}
    {{- fail "DCGM Exporter requires node placement and no SYS_ADMIN. Upgrade with --reset-then-reuse-values" -}}
  {{- end -}}
  {{- $service = printf "%s/%s:%v" (include "dcgm-exporter.namespace" .) (include "dcgm-exporter.fullname" .) .Values.service.port -}}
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
