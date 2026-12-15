#!/usr/bin/env bash
set -euo pipefail
fail() {
  echo "Insights render check failed at line $1" >&2
  exit 1
}
trap 'fail "$LINENO"' ERR

chart_dir="$(cd "$(dirname "$0")/.." && pwd)"
render() {
  helm template test "$chart_dir" --values "$chart_dir/test/test-values.yaml" \
    --show-only templates/agent-deployment.yaml --show-only templates/agent-rbac.yaml "$@"
}

cpu=agent.insights.cpuThrottling.enabled
preview=agent.metricsCPUThrottlingEnabled
standard=$(render)
# Both the released Agent and main leave collection off when the flag is absent.
[[ "$standard" != *METRICS_CPU_THROTTLING_ENABLED* && "$standard" == *nodes/proxy* && "$standard" == *pods/resize* ]] || fail "$LINENO"
check_off() {
  local manifest
  manifest=$(render "$@")
  [[ "$manifest" != *METRICS_CPU_THROTTLING_ENABLED* ]] || fail "$LINENO"
}
check_off --is-upgrade --set agent.insights=null
check_off --set "$preview=true"
check_off --set agent.kedifyConfiguration.telemetry.kubernetesResources.disabled=false
check_off --set "$cpu=false" --set "$preview=true"
check_off --set-string "$cpu=false"
check_off --set "$cpu=true" --set "$preview=false"
check_off --set "$cpu=true" --set-string "$preview=false"

enabled=$(render --set "$cpu=true")
check_enabled() {
  test "$(awk '/name: METRICS_CPU_THROTTLING_ENABLED$/ { getline; print $2 }' <<< "$1")" = '"true"'
}
check_enabled "$enabled"
# Enabling the collector changes only one environment variable.
without_cpu=$(sed '/name: METRICS_CPU_THROTTLING_ENABLED$/{N;d;}' <<< "$enabled")
[[ "$without_cpu" == "$standard" ]] || fail "$LINENO"
restricted=$(render --set "$cpu=true" --set global.features.podResourceProfilesEnabled=false --set agent.features.podResourceProfilesEnabled=false)
check_enabled "$restricted"
[[ "$restricted" != *nodes/proxy* && "$restricted" != *pods/resize* ]] || fail "$LINENO"

check_batch() {
  local expected=$1 scope=$2 manifest value
  shift 2
  # Read all roles and bindings, including the ones outside agent-rbac.yaml.
  manifest=$(helm template test "$chart_dir" -n release --values "$chart_dir/test/test-values.yaml" "$@")
  value=$(awk '/name: METRICS_BATCH_INSIGHTS_ENABLED$/ { getline; print $2 }' <<< "$manifest")
  if [[ "$expected" == true ]]; then
    test "$value" = '"true"'
  else
    [[ "$manifest" != *METRICS_BATCH_INSIGHTS_ENABLED* ]] || fail "$LINENO"
  fi
  if [[ "$scope" == static ]]; then
    value=$(awk '/name: METRICS_FOR_LABELED_NAMESPACES_ENABLED$/ { getline; print $2 }' <<< "$manifest")
    test "$value" = '"false"'
  fi
  ruby -ryaml -e '
    docs = YAML.load_stream(STDIN.read).compact
    grants = docs.flat_map do |doc|
      Array(doc["rules"]).map do |rule|
        next if (Array(rule["apiGroups"]) & ["batch", "*"]).empty?
        next if (Array(rule["resources"]) & ["cronjobs", "*"]).empty?
        [doc["kind"], doc.dig("metadata", "name"), rule]
      end.compact
    end
    role, namespaces = case ARGV.first
    when "cluster" then ["kedify-manager-role", ["*"]]
    when "static" then ["can-read-metrics", %w[null one release]]
    when "none" then [nil, []]
    else abort "unknown batch scope"
    end
    rule = {"apiGroups" => ["batch"], "resources" => ["cronjobs"], "verbs" => ["get"]}
    expected = role ? [["ClusterRole", role, rule]] : []
    abort "unexpected CronJob grants: #{grants.inspect}" unless grants == expected
    exit unless role
    agent = {"kind" => "ServiceAccount", "name" => "kedify-agent", "namespace" => "release"}
    bound = docs.select { |doc|
      doc.dig("roleRef", "kind") == "ClusterRole" && doc.dig("roleRef", "name") == role
    }.map do |binding|
      abort "unexpected subjects for #{role}" unless binding["subjects"] == [agent]
      binding["kind"] == "ClusterRoleBinding" ? "*" : binding.dig("metadata", "namespace")
    end
    abort "unexpected CronJob bindings: #{bound.inspect}" unless bound.sort == namespaces
  ' "$scope" <<< "$manifest"
}

batch=(--set agent.insights.batch.enabled=true)
fixed=(--set agent.features.recommendationsForLabeledNamespaces=false --set global.features.recommendationsForLabeledNamespaces=false)
selected=(--set 'agent.metricsWatchNamespace=one\,null')
check_batch false none
check_batch true cluster "${batch[@]}"
check_batch false none "${batch[@]}" --set agent.rbac.readMetrics=false
check_batch false none --set-string agent.insights.batch.enabled=false
check_batch false none --set agent.insights=null
check_batch true cluster "${batch[@]}" "${fixed[@]}" --set agent.metricsWatchNamespace=
# An empty CSV member means all namespaces to the Agent. Never turn a typo
# or a quoted scope switch into a cluster-wide grant.
reject_batch() {
  local error
  if error=$(render "${batch[@]}" "${fixed[@]}" "$@" 2>&1); then fail "$LINENO"; fi
  [[ "$error" == *"batch Insights"* ]] || fail "$LINENO"
}
reject_batch --set agent.metricsWatchNamespace=false
reject_batch --set 'agent.metricsWatchNamespace=one\,'
reject_batch --set 'agent.metricsWatchNamespace=one\, two'
reject_batch "${selected[@]}" --set-string agent.features.recommendationsForLabeledNamespaces=false
reject_batch "${selected[@]}" --set-string agent.rbac.create=false
check_batch true cluster "${batch[@]}" "${selected[@]}" "${fixed[@]}" --set global.features.recommendationsForLabeledNamespaces=true
check_batch true cluster "${batch[@]}" "${selected[@]}" "${fixed[@]}" --set agent.features.recommendationsForLabeledNamespaces=true
check_batch true static "${batch[@]}" "${fixed[@]}" "${selected[@]}"
check_batch true static "${batch[@]}" "${fixed[@]}" "${selected[@]}" --is-upgrade
check_batch false none "${fixed[@]}" "${selected[@]}"
check_batch true none "${batch[@]}" "${fixed[@]}" "${selected[@]}" --set agent.rbac.create=false
