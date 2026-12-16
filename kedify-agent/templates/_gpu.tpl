{{- define "kedify-agent.gpuService" -}}
{{- $gpu := (get (.Values.agent.insights | default dict) "gpu" | default dict) -}}
{{- $service := $gpu.existingService | default "" -}}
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
