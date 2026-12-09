#!/usr/bin/env bash
set -euo pipefail
trap 'echo "CPU throttling render check failed at line $LINENO" >&2' ERR

chart_dir="$(cd "$(dirname "$0")/.." && pwd)"
render() {
  helm template test "$chart_dir" --values "$chart_dir/test/test-values.yaml" \
    --show-only templates/agent-deployment.yaml --show-only templates/agent-rbac.yaml "$@"
}

collector_value() {
  awk '/name: METRICS_CPU_THROTTLING_ENABLED$/ { getline; print $2 }'
}

standard=$(render)
[[ "$(collector_value <<< "$standard")" == '"true"' && "$standard" == *nodes/proxy* ]]
disabled=$(render --set agent.insights.cpuThrottling.enabled=false)
[[ "$(collector_value <<< "$disabled")" == '"false"' ]]
# Helm --reuse-values can supply an older values tree with no Insights group.
legacy_tree=$(render --set agent.insights=null)
[[ "$(collector_value <<< "$legacy_tree")" == '"true"' ]]
string_opt_out=$(render --set-string agent.insights.cpuThrottling.enabled=false)
[[ "$(collector_value <<< "$string_opt_out")" == '"false"' ]]
preview_opt_out=$(render --set agent.metricsCPUThrottlingEnabled=false)
[[ "$(collector_value <<< "$preview_opt_out")" == '"false"' ]]

# The collector reuses kubelet access. An upgrade must not regrant access
# when administrators disable both features that previously supplied it.
restricted=$(render --set global.features.podResourceProfilesEnabled=false --set agent.features.podResourceProfilesEnabled=false)
[[ "$(collector_value <<< "$restricted")" == '"true"' ]]
[[ "$restricted" != *nodes/proxy* && "$restricted" != *pods/resize* ]]
# Turning off collection must preserve the existing profile permissions.
[[ "$disabled" == *nodes/proxy* && "$disabled" == *pods/resize* ]]

check_batch() {
  local expected=$1 manifest value
  shift
  manifest=$(render "$@")
  value=$(awk '/name: METRICS_BATCH_INSIGHTS_ENABLED$/ { getline; print $2 }' <<< "$manifest")
  [[ "$value" == "\"$expected\"" ]]
  ruby -ryaml -e '
    grants = YAML.load_stream(STDIN.read).compact.flat_map do |doc|
      Array(doc["rules"]).select { |rule| Array(rule["resources"]).include?("cronjobs") }.map do |rule|
        [doc["kind"], doc.dig("metadata", "name"), rule]
      end
    end
    rule = {"apiGroups" => ["batch"], "resources" => ["cronjobs"], "verbs" => ["get"]}
    expected = ARGV.first == "true" ? [["ClusterRole", "kedify-manager-role", rule]] : []
    abort "unexpected CronJob grants: #{grants.inspect}" unless grants == expected
  ' "$expected" <<< "$manifest"
}
check_batch false
check_batch true --set agent.insights.batch.enabled=true
check_batch false --set agent.insights.batch.enabled=true --set agent.rbac.readMetrics=false
check_batch false --set-string agent.insights.batch.enabled=false
check_batch false --set agent.insights=null
