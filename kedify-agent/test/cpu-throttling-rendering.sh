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

collector_value() {
  awk '/name: METRICS_CPU_THROTTLING_ENABLED$/ { getline; print $2 }'
}

# Bash 3.2 ignores errexit for a failed [[ ... ]] condition.
standard=$(render)
[[ "$(collector_value <<< "$standard")" == '"true"' && "$standard" == *nodes/proxy* ]] || fail "$LINENO"
disabled=$(render --set agent.insights.cpuThrottling.enabled=false)
[[ "$(collector_value <<< "$disabled")" == '"false"' ]] || fail "$LINENO"
# Helm --reuse-values can supply an older values tree with no Insights group.
legacy_tree=$(render --set agent.insights=null)
[[ "$(collector_value <<< "$legacy_tree")" == '"true"' ]] || fail "$LINENO"
string_opt_out=$(render --set-string agent.insights.cpuThrottling.enabled=false)
[[ "$(collector_value <<< "$string_opt_out")" == '"false"' ]] || fail "$LINENO"
preview_opt_out=$(render --set agent.metricsCPUThrottlingEnabled=false)
[[ "$(collector_value <<< "$preview_opt_out")" == '"false"' ]] || fail "$LINENO"

# The collector reuses kubelet access. An upgrade must not regrant access
# when administrators disable both features that previously supplied it.
restricted=$(render --set global.features.podResourceProfilesEnabled=false --set agent.features.podResourceProfilesEnabled=false)
[[ "$(collector_value <<< "$restricted")" == '"true"' ]] || fail "$LINENO"
[[ "$restricted" != *nodes/proxy* && "$restricted" != *pods/resize* ]] || fail "$LINENO"
# Turning off collection must preserve the existing profile permissions.
[[ "$disabled" == *nodes/proxy* && "$disabled" == *pods/resize* ]] || fail "$LINENO"

check_batch() {
  local expected=$1 scope=$2 manifest value
  shift 2
  # Read all roles and bindings, including the ones outside agent-rbac.yaml.
  manifest=$(helm template test "$chart_dir" -n release --values "$chart_dir/test/test-values.yaml" "$@")
  value=$(awk '/name: METRICS_BATCH_INSIGHTS_ENABLED$/ { getline; print $2 }' <<< "$manifest")
  test "$value" = "\"$expected\""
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
    when "static" then ["can-read-metrics", %w[one release two]]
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
selected=(--set 'agent.metricsWatchNamespace=one\,two')
check_batch false none
check_batch true cluster "${batch[@]}"
check_batch false none "${batch[@]}" --set agent.rbac.readMetrics=false
check_batch false none --set-string agent.insights.batch.enabled=false
check_batch false none --set agent.insights=null
check_batch true cluster "${batch[@]}" "${fixed[@]}" --set agent.metricsWatchNamespace=
check_batch true cluster "${batch[@]}" "${fixed[@]}" --set 'agent.metricsWatchNamespace=one\,'
check_batch true cluster "${batch[@]}" "${selected[@]}" "${fixed[@]}" --set global.features.recommendationsForLabeledNamespaces=true
check_batch true cluster "${batch[@]}" "${selected[@]}" "${fixed[@]}" --set agent.features.recommendationsForLabeledNamespaces=true
check_batch true static "${batch[@]}" "${fixed[@]}" "${selected[@]}"
check_batch true static "${batch[@]}" "${fixed[@]}" "${selected[@]}" --is-upgrade
check_batch false none "${fixed[@]}" "${selected[@]}"
check_batch true none "${batch[@]}" "${fixed[@]}" "${selected[@]}" --set agent.rbac.create=false
