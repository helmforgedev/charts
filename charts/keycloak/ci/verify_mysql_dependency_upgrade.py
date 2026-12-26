# SPDX-License-Identifier: Apache-2.0
"""Verify a published Keycloak 4.0.1 MySQL-backed release against the 26.8.4 candidate."""
import json
import os
import re
import secrets
import subprocess
import uuid
import time
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from verify_upgrade import forward

CHART = Path(__file__).resolve().parents[1]
CONTEXT = os.environ.get("HELMFORGE_KUBE_CONTEXT", "k3d-helmforge-tests-wsl")
OLD_VERSION = os.environ.get("HELMFORGE_PREVIOUS_CHART_VERSION", "4.0.1")


def run():
    if not CONTEXT.startswith("k3d-"):
        raise RuntimeError(f"Refusing non-k3d context {CONTEXT}")
    ns = "hf-kc-mysql-upgrade-" + uuid.uuid4().hex[:8]
    kub = ["kubectl", "--context", CONTEXT, "-n", ns]
    helm = ["helm", "--kube-context", CONTEXT, "-n", ns]
    password = secrets.token_urlsafe(32)
    client_secret = secrets.token_urlsafe(32)
    values = ["-f", str(CHART / "ci" / "subchart-mysql.yaml"), "--set-string", f"admin.password={password}"]
    wait = ["--wait", "--wait-for-jobs", "--timeout", "10m"]

    def execute(*args):
        try:
            return subprocess.check_output(args, text=True).strip()
        except subprocess.CalledProcessError as exc:
            raise RuntimeError(f"{args[0]} exited with status {exc.returncode}") from None

    def app_pods():
        selector = "app.kubernetes.io/instance=demo,app.kubernetes.io/name=keycloak"
        return json.loads(execute(*kub, "get", "pods", "-l", selector, "-o", "json"))["items"]

    def print_verbose_failure():
        # Diagnose only the disposable migration release after a failed Helm upgrade.
        patch = [{"op": "add", "path": "/spec/template/spec/containers/0/args/0", "value": "--verbose"}]
        execute(*kub, "patch", "deployment/demo-keycloak", "--type=json", "-p", json.dumps(patch))
        deadline = time.monotonic() + 120
        while time.monotonic() < deadline:
            for pod in app_pods():
                container = pod["spec"]["containers"][0]
                if "--verbose" not in container.get("args", []):
                    continue
                name = pod["metadata"]["name"]
                result = subprocess.run([*kub, "logs", name, "-c", "keycloak"],
                                        capture_output=True, text=True)
                if "Error details" in result.stdout or "Caused by:" in result.stdout:
                    print(result.stdout, flush=True)
                    return
            time.sleep(5)

    def pvc_ids():
        claims = json.loads(execute(*kub, "get", "pvc", "-o", "json"))["items"]
        return {claim["metadata"]["name"]: claim["metadata"]["uid"] for claim in claims}

    def sql(query):
        return execute(*kub, "exec", "demo-mysql-0", "-c", "mysql", "--", "sh", "-ec",
                       'MYSQL_PWD="$MYSQL_PASSWORD" exec mysql --protocol=socket -u "$MYSQL_USER" "$MYSQL_DATABASE" -NB -e "$1"',
                       "sql", query)

    def token(base, realm):
        data = (dict(grant_type="password", client_id="admin-cli", username="admin", password=password)
                if realm == "master" else dict(grant_type="client_credentials", client_id="worker", client_secret=client_secret))
        with urlopen(base + f"/realms/{realm}/protocol/openid-connect/token", urlencode(data).encode(), timeout=30) as response:
            return json.load(response)["access_token"]

    execute(*kub, "create", "namespace", ns)
    try:
        execute(*helm, "install", "demo", "oci://ghcr.io/helmforgedev/helm/keycloak",
                "--version", OLD_VERSION, *values, *wait)
        claims = pvc_ids()
        assert claims and sql("SELECT VERSION()").startswith("26.10.0")
        old_uid = execute(*kub, "get", "pod", "demo-mysql-0", "-o", "jsonpath={.metadata.uid}")
        table = sql("SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA='keycloak' AND LOWER(TABLE_NAME)='databasechangelog'")
        assert table.lower() == "databasechangelog"
        columns = sql("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='keycloak' AND LOWER(TABLE_NAME)='databasechangelog' ORDER BY ORDINAL_POSITION")
        null_rows = sql(f"SELECT COUNT(*) FROM keycloak.`{table}` WHERE FILENAME IS NULL OR AUTHOR IS NULL OR ID IS NULL OR ORDEREXECUTED IS NULL")
        print(f"Liquibase history table {table}; columns {columns.splitlines()}; rows with null required fields {null_rows}", flush=True)
        sql("CREATE TABLE keycloak.helmforge_dependency_probe (id INT PRIMARY KEY, payload VARCHAR(64)); "
            "INSERT INTO keycloak.helmforge_dependency_probe VALUES (42, 'retained-42')")
        with forward(kub, 8080) as port:
            base = "http://127.0.0.1:" + port
            access = token(base, "master")
            client = dict(clientId="worker", serviceAccountsEnabled=True, publicClient=False, secret=client_secret)
            payload = dict(realm="retained", enabled=True, clients=[client])
            request = Request(base + "/admin/realms", json.dumps(payload).encode(),
                              {"Authorization": "Bearer " + access, "Content-Type": "application/json"})
            with urlopen(request, timeout=30) as response:
                assert response.status == 201
            assert token(base, "retained")
        # The upstream database migration procedure requires old nodes to stop first.
        old_app_pods = [pod["metadata"]["name"] for pod in app_pods()]
        assert old_app_pods
        execute(*kub, "scale", "deployment/demo-keycloak", "--replicas=0")
        for name in old_app_pods:
            execute(*kub, "wait", "--for=delete", f"pod/{name}", "--timeout=3m")
        assert not app_pods()
        assert "filename" in columns.splitlines() and null_rows == "0"
        history_count = sql("SELECT COUNT(*) FROM DATABASECHANGELOG")
        readme = (CHART / "README.md").read_text(encoding="utf-8")
        migration = re.search(r"```sql\n(ALTER TABLE DATABASECHANGELOG\n.*?)\n```", readme, re.DOTALL)
        assert migration, "The README must document the MySQL column normalization"
        sql(migration.group(1))
        normalized = sql("SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() "
                         "AND UPPER(TABLE_NAME) IN ('DATABASECHANGELOG', 'DATABASECHANGELOGLOCK') "
                         "ORDER BY TABLE_NAME, ORDINAL_POSITION").splitlines()
        assert len(normalized) == 18 and all(name == name.upper() for name in normalized), normalized
        assert sql("SELECT COUNT(*) FROM DATABASECHANGELOG") == history_count
        try:
            execute(*helm, "upgrade", "demo", str(CHART), "--reset-then-reuse-values", *values,
                    "--wait", "--wait-for-jobs", "--timeout", "6m")
        except RuntimeError:
            print_verbose_failure()
            raise
        if execute(*kub, "get", "pod", "demo-mysql-0", "-o", "jsonpath={.metadata.uid}") == old_uid:
            execute(*kub, "delete", "pod", "demo-mysql-0", "--wait=true")
        execute(*kub, "rollout", "status", "statefulset/demo-mysql", "--timeout=8m")
        execute(*kub, "wait", "--for=condition=Ready", "pod/demo-mysql-0", "--timeout=8m")
        assert execute(*kub, "get", "pod", "demo-mysql-0", "-o", "jsonpath={.metadata.uid}") != old_uid
        assert claims == pvc_ids()
        assert sql("SELECT VERSION()").startswith("26.10.0")
        assert sql("SELECT payload FROM keycloak.helmforge_dependency_probe WHERE id=42") == "retained-42"
        deployment = json.loads(execute(*kub, "get", "deployment", "demo-keycloak", "-o", "json"))
        assert any(container["image"] == "quay.io/keycloak/keycloak:26.8.4"
                   for container in deployment["spec"]["template"]["spec"]["containers"])
        with forward(kub, 8080) as port:
            assert token("http://127.0.0.1:" + port, "retained")
        print(f"PASS: MySQL {sql('SELECT VERSION()')}; retained PVC UIDs {claims}; SQL row, realm and client token verified after upgrade")
    finally:
        execute(*kub, "delete", "namespace", ns, "--timeout=5m")


if __name__ == "__main__":
    run()
