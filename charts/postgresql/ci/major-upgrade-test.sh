#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

context="${HELMFORGE_KUBE_CONTEXT:-k3d-helmforge-tests-wsl}"
previous_chart_version="${HELMFORGE_PREVIOUS_CHART_VERSION:-2.2.3}"
previous_app_version="${HELMFORGE_PREVIOUS_APP_VERSION:-18.7}"
current_app_version="${HELMFORGE_CURRENT_APP_VERSION:-19.0}"
namespace="postgresql-major-migration-${RANDOM}-${RANDOM}"
old_release="postgresql18"
new_release="postgresql19"
dump_file="$(mktemp)"
kubectl_bin="kubectl"
helm_bin="helm"

if command -v kubectl.exe >/dev/null 2>&1 && command -v helm.exe >/dev/null 2>&1; then
  kubectl_bin="kubectl.exe"
  helm_bin="helm.exe"
fi

fail() {
  echo "major-upgrade-test: $*" >&2
  exit 1
}

cleanup() {
  rm -f "${dump_file}"
  if [[ -n "${context}" ]]; then
    "${kubectl_bin}" --context "${context}" delete namespace "${namespace}" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

[[ -n "${context}" ]] || fail "HELMFORGE_KUBE_CONTEXT is required"
[[ "${context}" == k3d-* ]] || fail "refusing to run against non-k3d context ${context}"
"${kubectl_bin}" config get-contexts "${context}" >/dev/null 2>&1 || fail "Kubernetes context ${context} does not exist"
[[ "${previous_app_version%%.*}" == "18" ]] || fail "expected previous PostgreSQL major 18, got ${previous_app_version}"
[[ "${current_app_version%%.*}" == "19" ]] || fail "expected current PostgreSQL major 19, got ${current_app_version}"

"${kubectl_bin}" --context "${context}" create namespace "${namespace}" >/dev/null

"${helm_bin}" install "${old_release}" oci://ghcr.io/helmforgedev/helm/postgresql \
  --version "${previous_chart_version}" \
  --kube-context "${context}" \
  --namespace "${namespace}" \
  --set-string auth.postgresPassword=migration-postgres-password \
  --set-string auth.password=migration-app-password \
  --wait --timeout 8m

old_pod="${old_release}-postgresql-0"
old_major="$("${kubectl_bin}" --context "${context}" exec -n "${namespace}" "${old_pod}" -- \
  bash -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -U postgres -d app -tAc "SHOW server_version_num"' | tr -d '[:space:]' | cut -c1-2)"
[[ "${old_major}" == "18" ]] || fail "source server is PostgreSQL ${old_major}, expected 18"

"${kubectl_bin}" --context "${context}" exec -n "${namespace}" "${old_pod}" -- bash -ec \
  'PGPASSWORD="$POSTGRES_PASSWORD" psql -v ON_ERROR_STOP=1 -U postgres -d app <<"SQL"
CREATE TABLE helmforge_migration_probe (
  id integer PRIMARY KEY,
  payload text NOT NULL
);
ALTER TABLE helmforge_migration_probe OWNER TO app;
SET ROLE app;
INSERT INTO helmforge_migration_probe (id, payload) VALUES
  (1, '\''retained-from-postgresql-18'\''),
  (2, '\''deterministic-second-row'\'');
RESET ROLE;
SQL'

"${kubectl_bin}" --context "${context}" exec -n "${namespace}" "${old_pod}" -- bash -ec \
  'PGPASSWORD="$POSTGRES_PASSWORD" pg_dump --format=custom -U postgres -d app' \
  > "${dump_file}"
[[ -s "${dump_file}" ]] || fail "source dump is empty"

"${helm_bin}" install "${new_release}" . \
  --kube-context "${context}" \
  --namespace "${namespace}" \
  --set-string auth.postgresPassword=migration-postgres-password \
  --set-string auth.password=migration-app-password \
  --wait --timeout 8m

new_pod="${new_release}-postgresql-0"
"${kubectl_bin}" --context "${context}" exec -i -n "${namespace}" "${new_pod}" -- bash -ec \
  'PGPASSWORD="$POSTGRES_PASSWORD" pg_restore --clean --if-exists --exit-on-error -U postgres -d app' \
  < "${dump_file}"

new_major="$("${kubectl_bin}" --context "${context}" exec -n "${namespace}" "${new_pod}" -- \
  bash -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -U postgres -d app -tAc "SHOW server_version_num"' | tr -d '[:space:]' | cut -c1-2)"
[[ "${new_major}" == "19" ]] || fail "target server is PostgreSQL ${new_major}, expected 19"

result="$("${kubectl_bin}" --context "${context}" exec -n "${namespace}" "${new_pod}" -- \
  bash -ec 'PGPASSWORD="$APP_PASSWORD" psql -U app -d app -Atc "SELECT id || '\''='\'' || payload FROM helmforge_migration_probe ORDER BY id"')"
expected=$'1=retained-from-postgresql-18\n2=deterministic-second-row'
[[ "${result}" == "${expected}" ]] || fail "restored data did not match the deterministic source rows"

owner="$("${kubectl_bin}" --context "${context}" exec -n "${namespace}" "${new_pod}" -- \
  bash -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -U postgres -d app -Atc "SELECT tableowner FROM pg_tables WHERE schemaname = '\''public'\'' AND tablename = '\''helmforge_migration_probe'\''"')"
[[ "${owner}" == "app" ]] || fail "restored table owner is ${owner}, expected app"

echo "major-upgrade-test: PostgreSQL ${previous_app_version} chart ${previous_chart_version} -> ${current_app_version}; deterministic data verified"
