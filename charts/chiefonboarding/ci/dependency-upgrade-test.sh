#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

context="${HELMFORGE_KUBE_CONTEXT:-k3d-helmforge-tests-wsl}"
previous_chart="${HELMFORGE_PREVIOUS_CHART_VERSION:-1.1.22}"
namespace="chiefonboarding-dependency-upgrade-${RANDOM}"
release="chiefonboarding-upgrade"
helm_bin=helm
kubectl_bin=kubectl
jq_bin=jq
if command -v helm.exe >/dev/null 2>&1 && command -v kubectl.exe >/dev/null 2>&1; then
  helm_bin=helm.exe
  kubectl_bin=kubectl.exe
  jq_bin=jq.exe
fi
[[ "$context" == k3d-* ]] || { echo "Refusing non-k3d context: $context" >&2; exit 1; }
"$kubectl_bin" config get-contexts "$context" >/dev/null
cleanup() {
  "$kubectl_bin" --context "$context" delete namespace "$namespace" --ignore-not-found --timeout=180s >/dev/null 2>&1 || true
}
trap cleanup EXIT
kube() { "$kubectl_bin" --context "$context" -n "$namespace" "$@"; }
helm_release() { "$helm_bin" "$@" --kube-context "$context" --namespace "$namespace"; }
postgres_pod="${release}-postgresql-0"
query() {
  kube exec "$postgres_pod" -- env PGPASSWORD=chiefonboarding-migration-app-password \
    psql -U chiefonboarding -d chiefonboarding -v ON_ERROR_STOP=1 -tAc "$1" | tr -d '\r'
}
claim_for_postgres() {
  kube get pod "$postgres_pod" -o json |
    "$jq_bin" -er '[.spec.volumes[] | select(.persistentVolumeClaim != null) | .persistentVolumeClaim.claimName] | if length == 1 then .[0] else error("Expected one database data claim") end'
}

"$kubectl_bin" --context "$context" create namespace "$namespace" >/dev/null
common=(--set-string postgresql.auth.postgresPassword=chiefonboarding-migration-root-password \
  --set-string postgresql.auth.password=chiefonboarding-migration-app-password \
  --set-string chiefonboarding.secretKey=chiefonboarding-migration-secret-key-only-for-testing)
helm_release install "$release" oci://ghcr.io/helmforgedev/helm/chiefonboarding \
  --version "$previous_chart" "${common[@]}" --wait --wait-for-jobs --timeout 10m
[[ "$(query 'SHOW server_version_num')" == 180007 ]]
claim="$(claim_for_postgres)"
claim_uid="$(kube get pvc "$claim" -o jsonpath='{.metadata.uid}')"
old_uid="$(kube get pod "$postgres_pod" -o jsonpath='{.metadata.uid}')"
query "CREATE TABLE helmforge_dependency_probe (id integer PRIMARY KEY, payload text); INSERT INTO helmforge_dependency_probe VALUES (1, 'retained-chiefonboarding-data');" >/dev/null
[[ "$(query 'SELECT payload FROM helmforge_dependency_probe WHERE id=1')" == retained-chiefonboarding-data ]]

helm_release upgrade "$release" . --reset-then-reuse-values "${common[@]}" --wait --wait-for-jobs --timeout 10m
# Exercise a real database restart even if the compatible image pin did not change.
if [[ "$(kube get pod "$postgres_pod" -o jsonpath='{.metadata.uid}')" == "$old_uid" ]]; then
  kube delete pod "$postgres_pod" --wait=true --timeout=180s
fi
kube rollout status "statefulset/${release}-postgresql" --timeout=8m
kube wait --for=condition=Ready "pod/$postgres_pod" --timeout=8m
[[ "$(kube get pod "$postgres_pod" -o jsonpath='{.metadata.uid}')" != "$old_uid" ]]
[[ "$(claim_for_postgres)" == "$claim" ]]
[[ "$(kube get pvc "$claim" -o jsonpath='{.metadata.uid}')" == "$claim_uid" ]]
[[ "$(query 'SHOW server_version_num')" == 180007 ]]
[[ "$(query 'SELECT payload FROM helmforge_dependency_probe WHERE id=1')" == retained-chiefonboarding-data ]]
node scripts/runtime-smoke.mjs "$context" "$namespace" "$release"
printf 'ChiefOnboarding dependency upgrade: PostgreSQL 18.7 and stored data retained on the existing claim after database Pod replacement.\n'
