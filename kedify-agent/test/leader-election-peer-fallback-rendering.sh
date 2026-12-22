#!/usr/bin/env bash

set -euo pipefail

chart_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
default_render="$(mktemp)"
legacy_render="$(mktemp)"
enabled_render="$(mktemp)"
trap 'rm -f "${default_render}" "${legacy_render}" "${enabled_render}"' EXIT

render() {
  helm template test "${chart_dir}" \
    --namespace keda \
    --values "${chart_dir}/test/test-values.yaml" \
    "$@"
}

render --set agent.replicas=3 >"${default_render}"
# Releases upgraded with --reuse-values carry values from before agent.leaderElection existed.
if ! render --set agent.replicas=3 --set agent.leaderElection=null >"${legacy_render}"; then
  echo "Render without agent.leaderElection must succeed" >&2
  exit 1
fi
if ! diff -u "${default_render}" "${legacy_render}" >&2; then
  echo "Render without agent.leaderElection must match the default render" >&2
  exit 1
fi
for unexpected in 'leader-elect-peer-fallback' 'POD_IP' 'name: peer'; do
  if grep -qF -- "${unexpected}" "${default_render}"; then
    echo "Default render must not contain ${unexpected}" >&2
    exit 1
  fi
done

render --set agent.replicas=3 --set agent.leaderElection.peerFallback.enabled=true \
  --set agent.leaderElection.peerFallback.port=9555 >"${enabled_render}"
for expected in '- --leader-elect-peer-fallback' '- --leader-elect-voters=3' \
  '- --leader-elect-peer-bind-address=:9555' 'fieldPath: status.podIP' 'fieldPath: metadata.name' \
  'containerPort: 9555'; do
  if ! grep -qF -- "${expected}" "${enabled_render}"; then
    echo "Enabled render is missing ${expected}" >&2
    exit 1
  fi
done

if render --set agent.replicas=1 --set agent.leaderElection.peerFallback.enabled=true >/dev/null 2>&1; then
  echo "A single voter must be rejected" >&2
  exit 1
fi

echo "Leader election peer fallback rendering OK"
