#!/usr/bin/env bash

set -euo pipefail

chart_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
default_render="$(mktemp)"
legacy_render="$(mktemp)"
enabled_render="$(mktemp)"
trap 'rm -f "${default_render}" "${legacy_render}" "${enabled_render}"' EXIT

render() {
  helm template test "${chart_dir}" --namespace keda --set operator.replicaCount=3 \
    --set networkPolicy.enabled=true --set networkPolicy.flavor=kubernetes "$@"
}

render >"${default_render}"
# Releases upgraded with --reuse-values carry values from before kedify.leaderElection existed.
if ! render --set kedify.leaderElection=null >"${legacy_render}"; then
  echo "Render without kedify.leaderElection must succeed" >&2
  exit 1
fi
if ! diff -u "${default_render}" "${legacy_render}" >&2; then
  echo "Render without kedify.leaderElection must match the default render" >&2
  exit 1
fi
for unexpected in 'leader-elect-peer-fallback' 'POD_IP' 'peer-key' 'name: peer'; do
  if grep -qF -- "${unexpected}" "${default_render}"; then
    echo "Default render must not contain ${unexpected}" >&2
    exit 1
  fi
done

render --set kedify.leaderElection.peerFallback.enabled=true --set kedify.leaderElection.peerFallback.port=9555 \
  --set operator.leaderElectionID=custom.keda.sh >"${enabled_render}"
for expected in '- "--leader-elect-peer-fallback"' '- "--leader-elect-voters=3"' \
  '- "--leader-elect-peer-bind-address=:9555"' 'fieldPath: status.podIP' 'containerPort: 9555' \
  '- "custom.keda.sh-peer-key"' 'port: 9555'; do
  if ! grep -qF -- "${expected}" "${enabled_render}"; then
    echo "Enabled render is missing ${expected}" >&2
    exit 1
  fi
done

if render --set operator.replicaCount=1 --set kedify.leaderElection.peerFallback.enabled=true >/dev/null 2>&1; then
  echo "A single voter must be rejected" >&2
  exit 1
fi

echo "Leader election peer fallback rendering OK"
