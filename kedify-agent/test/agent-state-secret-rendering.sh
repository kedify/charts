#!/usr/bin/env bash

set -euo pipefail

chart_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
default_render="$(mktemp)"
enabled_render="$(mktemp)"
legacy_render="$(mktemp)"
trap 'rm -f "${default_render}" "${enabled_render}" "${legacy_render}"' EXIT

render() {
  helm template test "${chart_dir}" \
    --namespace keda \
    --values "${chart_dir}/test/test-values.yaml" \
    "$@"
}

render >"${default_render}"
# Releases upgraded with --reuse-values carry values from before agentStateSecret existed.
# Helm may warn on stderr about the nulled key; only stdout is compared.
if ! render --set agent.agentStateSecret=null >"${legacy_render}"; then
  echo "Render without agent.agentStateSecret must succeed" >&2
  exit 1
fi
if ! diff -u "${default_render}" "${legacy_render}" >&2; then
  echo "Render without agent.agentStateSecret must match the default render" >&2
  exit 1
fi
render --set agent.agentStateSecret.enabled=true --set agent.agentStateSecret.name=custom-state >"${enabled_render}"

for unexpected in 'agent-state-secret.yaml' 'KEDIFY_AGENT_STATE_SECRET'; do
  if grep -qF -- "${unexpected}" "${default_render}"; then
    echo "Default render must not contain ${unexpected}" >&2
    exit 1
  fi
done

# Print the rendered document that came from the given template.
document() {
  awk -v src="# Source: kedify-agent/templates/$1" '
    /^---/ { inside = 0 }
    $0 == src { inside = 1 }
    inside { print }
  ' "${enabled_render}"
}

state_secret=$(document agent-state-secret.yaml)
if ! grep -qx '  name: "custom-state"' <<<"${state_secret}"; then
  echo "Enabled render is missing the agent state Secret" >&2
  exit 1
fi
if grep -qE '^(data|stringData):' <<<"${state_secret}"; then
  echo "Agent state Secret must be rendered without data so Helm never owns agent-written keys" >&2
  exit 1
fi
if ! grep -qF 'kedify.io/agent-state: "true"' <<<"${state_secret}"; then
  echo "Agent state Secret is missing the kedify.io/agent-state label" >&2
  exit 1
fi

if ! document agent-deployment.yaml | grep -A1 -F -- '- name: KEDIFY_AGENT_STATE_SECRET' | grep -qF 'value: "custom-state"'; then
  echo "Agent Deployment must point KEDIFY_AGENT_STATE_SECRET at the state Secret" >&2
  exit 1
fi

echo "Agent state Secret rendering OK"
