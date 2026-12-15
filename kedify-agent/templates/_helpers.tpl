{{/*
Expand the name of the chart.
*/}}
{{- define "kedify-agent.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "kedify-agent.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "kedify-agent.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "kedify-agent.labels" -}}
helm.sh/chart: {{ include "kedify-agent.chart" . }}
{{ include "kedify-agent.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "kedify-agent.selectorLabels" -}}
app.kubernetes.io/name: {{ include "kedify-agent.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "kedify-agent.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "kedify-agent.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/* Returns true when either the agent feature or its global feature value is enabled. */}}
{{- define "kedify-agent.featureEnabled" -}}
{{- $context := index . 0 -}}
{{- $feature := index . 1 -}}
{{- $globalFeatures := default (dict) $context.Values.global.features -}}
{{- if or (index $context.Values.agent.features $feature) (index $globalFeatures $feature) -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/* Returns true when a nested multi-cluster feature is enabled for the agent or globally. */}}
{{- define "kedify-agent.multiclusterFeatureEnabled" -}}
{{- $context := index . 0 -}}
{{- $feature := index . 1 -}}
{{- $globalFeatures := default (dict) $context.Values.global.features -}}
{{- $globalMulticluster := default (dict) (index $globalFeatures "multicluster") -}}
{{- $agentFeatures := default (dict) $context.Values.agent.features -}}
{{- $agentMulticluster := default (dict) (index $agentFeatures "multicluster") -}}
{{- if or (index $agentMulticluster $feature) (index $globalMulticluster $feature) -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/* Return and validate the globally selected multicluster scaling model. */}}
{{- define "kedify-agent.multiclusterType" -}}
{{- $globalFeatures := default (dict) .Values.global.features -}}
{{- $multicluster := default (dict) (index $globalFeatures "multicluster") -}}
{{- $type := default "distributed" (index $multicluster "type") -}}
{{- if not (has $type (list "distributed" "dedicated")) -}}
  {{- fail "global.features.multicluster.type must be distributed or dedicated" -}}
{{- end -}}
{{- $type -}}
{{- end }}

{{/* Existing global and Agent-scoped switches select distributed mode. */}}
{{- define "kedify-agent.distributedMulticlusterEnabled" -}}
{{- $globalFeatures := default (dict) .Values.global.features -}}
{{- $global := default (dict) (index $globalFeatures "multicluster") -}}
{{- $agentFeatures := default (dict) .Values.agent.features -}}
{{- $agent := default (dict) (index $agentFeatures "multicluster") -}}
{{- $globalDistributed := and (index $global "enabled") (eq (include "kedify-agent.multiclusterType" .) "distributed") -}}
{{- if or $globalDistributed (index $agent "enabled") -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/* Dedicated mode is global because KEDA and KPA consume the same value. */}}
{{- define "kedify-agent.dedicatedMulticlusterEnabled" -}}
{{- $globalFeatures := default (dict) .Values.global.features -}}
{{- $global := default (dict) (index $globalFeatures "multicluster") -}}
{{- if and (index $global "enabled") (eq (include "kedify-agent.multiclusterType" .) "dedicated") -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/*
CRD installation labels
*/}}
{{- define "crdInstall" -}}
{{- printf "%s-%s" ( include "kedify-agent.name" . ) "crd-install" | replace "+" "_" | trimSuffix "-" -}}
{{- end -}}

{{- define "crdInstallAnnotations" -}}
{{- if eq .Values.hooks "helm" }}
"helm.sh/hook": "pre-install,pre-upgrade"
"helm.sh/hook-delete-policy": "before-hook-creation,hook-succeeded,hook-failed"
{{- end }}
{{- end -}}

{{/* Create a label which can be used to select any orphaned crd-install hook resources */}}
{{- define "crdInstallSelector" -}}
{{- printf "%s" "crd-install-hook" -}}
{{- end -}}

{{/* Get the fully qualified names of all CRDs inside /files/crds directory */}}
{{- define "getCrdFQNames" -}}
{{- range $path, $_ := .Files.Glob "files/crds/**" }}
{{- printf "%s\n" (( $.Files.Get $path | fromYaml).metadata).name -}}
{{- end -}}
{{- end -}}

{{/* Use one application scope for the Agent and its metrics RoleBindings. */}}
{{- define "kedify-agent.metricsNamespaces" -}}
{{- $names := (.Values.agent.insights | default dict).namespaces -}}
{{- if kindIs "invalid" $names -}}
  {{- .Values.agent.metricsWatchNamespace | default "" -}}
{{- else -}}
  {{- if .Values.agent.metricsWatchNamespace -}}
    {{- fail "remove agent.metricsWatchNamespace before setting agent.insights.namespaces" -}}
  {{- end -}}
  {{- if or (not (kindIs "slice" $names)) (not $names) -}}
    {{- fail "agent.insights.namespaces must be a non-empty list of namespace names" -}}
  {{- end -}}
  {{- range $name := $names -}}
    {{- if or (not (kindIs "string" $name)) (gt (len $name) 63) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $name)) -}}
      {{- fail "agent.insights.namespaces must contain valid Kubernetes namespace names" -}}
    {{- end -}}
  {{- end -}}
  {{- if ne (len (uniq $names)) (len $names) -}}
    {{- fail "agent.insights.namespaces must contain distinct names" -}}
  {{- end -}}
  {{- join "," $names -}}
{{- end -}}
{{- end -}}

{{/* An omitted preference preserves existing monitoring, including on upgrade. */}}
{{- define "kedify-agent.insightsDisabled" -}}
{{- $enabled := (.Values.agent.insights | default dict).enabled -}}
{{- if not (kindIs "invalid" $enabled) -}}
  {{- if not (kindIs "bool" $enabled) }}{{ fail "agent.insights.enabled must be true, false or null" }}{{ end -}}
  {{- if not $enabled }}true{{ end -}}
{{- end -}}
{{- end -}}

{{/* Keep the enrollment preference in the Deployment, but omit its grants during opt-out. */}}
{{- define "kedify-agent.labeledNamespaces" -}}
{{- and (not (include "kedify-agent.insightsDisabled" .)) (eq (include "kedify-agent.configuredLabels" .) "true") -}}
{{- end -}}

{{- define "kedify-agent.configuredLabels" -}}
{{- $insights := .Values.agent.insights | default dict -}}
{{- $include := dig "includeLabeledNamespaces" true $insights -}}
{{- if not (kindIs "bool" $include) -}}
  {{- fail "agent.insights.includeLabeledNamespaces must be a boolean" -}}
{{- end -}}
{{- if $insights.namespaces -}}
  {{- if and $include (or (not .Values.agent.features.recommendationsForLabeledNamespaces) (not .Values.global.features.recommendationsForLabeledNamespaces)) -}}
    {{- fail "remove both deprecated recommendationsForLabeledNamespaces overrides and set agent.insights.includeLabeledNamespaces instead" -}}
  {{- end -}}
  {{- $include -}}
{{- else if not $include -}}
  {{- fail "agent.insights.includeLabeledNamespaces=false requires a non-empty agent.insights.namespaces list" -}}
{{- else -}}
  {{- include "kedify-agent.featureEnabled" (list . "recommendationsForLabeledNamespaces") -}}
{{- end -}}
{{- end -}}

{{/* The batch collector and its owner check share one opt-in, even with external RBAC. */}}
{{- define "kedify-agent.batchCronJobRole" -}}
{{- $insights := .Values.agent.insights | default dict -}}
{{- if and $insights.enabled (eq (toString .Values.agent.rbac.readMetrics) "true") -}}
  {{- /* The Agent splits without trimming. An empty CSV member means all namespaces. */ -}}
  {{- $scope := .Values.agent.metricsWatchNamespace -}}
  {{- if or $insights.namespaces (kindIs "invalid" $scope) -}}
    {{- $scope = include "kedify-agent.metricsNamespaces" . -}}
  {{- else if or (not (kindIs "string" $scope)) (regexMatch `(^,|,,|,$|\s)` $scope) -}}
    {{- fail "batch Insights requires agent.metricsWatchNamespace to be an empty string or a comma-separated list without spaces or empty entries" -}}
  {{- end -}}
  {{- /* The existing RBAC and feature switches treat a quoted false as truthy. */ -}}
  {{- range $flag := list .Values.agent.rbac.create .Values.agent.features.recommendationsForLabeledNamespaces .Values.global.features.recommendationsForLabeledNamespaces -}}
    {{- if and $flag (not (kindIs "bool" $flag)) -}}
      {{- fail "batch Insights requires unquoted booleans for agent.rbac.create and both recommendationsForLabeledNamespaces settings" -}}
    {{- end -}}
  {{- end -}}
  {{- /* Only a fixed list can use the existing namespaced metrics bindings. */ -}}
  {{- $labeled := eq (include "kedify-agent.labeledNamespaces" .) "true" -}}
  {{- if or $labeled (not $scope) -}}kedify-manager-role{{- else -}}can-read-metrics{{- end -}}
{{- end -}}
{{- end -}}

{{- define "kedify-agent.batchCronJobRule" -}}
- apiGroups: ["batch"]
  resources: ["cronjobs"]
  verbs: ["get"]
{{- end -}}
