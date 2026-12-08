#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

context="${HELMFORGE_KUBE_CONTEXT:-k3d-helmforge-tests-wsl}"
previous_chart="${HELMFORGE_PREVIOUS_CHART_VERSION:-1.2.2}"
previous_app="${HELMFORGE_PREVIOUS_APP_VERSION:-3.9.7}"
current_app="${HELMFORGE_CURRENT_APP_VERSION:-3.10.0}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."
namespace="zookeeper-major-${RANDOM}-${RANDOM}"
release=zookeeper-migration

if command -v kubectl.exe >/dev/null && command -v helm.exe >/dev/null; then
  kubectl_bin=kubectl.exe
  helm_bin=helm.exe
else
  kubectl_bin=kubectl
  helm_bin=helm
fi

[[ "$context" == k3d-* ]] || { echo "A k3d lab context is required." >&2; exit 1; }
"$kubectl_bin" config get-contexts "$context" >/dev/null

kube() {
  MSYS2_ARG_CONV_EXCL="*" "$kubectl_bin" --context "$context" --namespace "$namespace" "$@"
}

chart() {
  "$helm_bin" --kube-context "$context" --namespace "$namespace" "$@"
}

zk() {
  kube exec "$1" -- zkCli.sh -server 127.0.0.1:2181 "${@:2}"
}

claims() {
  kube get pvc --no-headers -o 'custom-columns=NAME:.metadata.name,UID:.metadata.uid' |
    tr -d '\r' | sort
}

cleanup() {
  kube delete namespace "$namespace" --ignore-not-found --timeout=120s >/dev/null
}

kube create namespace "$namespace" >/dev/null
trap cleanup EXIT

chart install "$release" oci://ghcr.io/helmforgedev/helm/zookeeper \
  --version "$previous_chart" --set-string "image.tag=$previous_app" --wait --timeout 5m

previous_claims="$(claims)"
[[ "$(printf '%s\n' "$previous_claims" | wc -l)" -eq 3 ]] || {
  echo "The previous ZooKeeper quorum must have three persistent claims." >&2
  exit 1
}

source_pod="$release-0"
probe=/helmforge-migration-probe
payload=helmforge-zookeeper-3.9-migration
kube exec "$source_pod" -- bash -ec 'printf srvr | nc -w 5 127.0.0.1 2181' |
  grep -F "Zookeeper version: $previous_app"
zk "$source_pod" create "$probe" "$payload"
zk "$source_pod" get "$probe" | tr -d '\r' | grep -Fx "$payload"

chart upgrade "$release" . --reset-then-reuse-values \
  --set-string "image.tag=$current_app" --wait --timeout 5m

[[ "$(claims)" == "$previous_claims" ]] || {
  echo "The ZooKeeper upgrade changed the existing persistent claims." >&2
  exit 1
}

for ordinal in 0 1 2; do
  pod="$release-$ordinal"
  image="$(kube get pod "$pod" -o 'jsonpath={.spec.containers[0].image}')"
  [[ "$image" == *":$current_app" ]] || { echo "$pod runs $image" >&2; exit 1; }
  kube exec "$pod" -- bash -ec 'printf srvr | nc -w 5 127.0.0.1 2181' |
    grep -F "Zookeeper version: $current_app"
  zk "$pod" get "$probe" | tr -d '\r' | grep -Fx "$payload"
done

echo "ZooKeeper $previous_app to $current_app preserved seeded data on all three peers."
