# SPDX-License-Identifier: Apache-2.0
"""Exercise a MySQL Helm upgrade and rollback in an isolated k3d namespace."""
import json
import subprocess
import uuid
from pathlib import Path

chart = Path(__file__).resolve().parents[1]
context = "k3d-helmforge-tests-wsl"
namespace = "hf-mysql-upgrade-" + uuid.uuid4().hex[:8]
kubectl = ["kubectl", "--context", context, "-n", namespace]
helm = ["helm", "--kube-context", context, "-n", namespace]
wait = ["--wait", "--timeout", "8m"]


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def sql(query):
    return run(*kubectl, "exec", "demo-mysql-0", "-c", "mysql", "--", "sh", "-ec",
               'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -h demo-mysql -P 13307 -uroot -NB -e "$1"',
               "sql", query)


def pvc_uid():
    return json.loads(run(*kubectl, "get", "pvc", "-o", "json"))["items"][0]["metadata"]["uid"]


def verify():
    run(*kubectl, "create", "namespace", namespace)
    try:
        run(*helm, "install", "demo", "mysql", "--repo", "https://repo.helmforge.dev",
            "--version", "2.4.2", "--set", "service.port=13307", *wait)
        uid = pvc_uid()
        sql("CREATE TABLE app.upgrade_probe (id INT PRIMARY KEY); INSERT INTO app.upgrade_probe VALUES (42)")
        run(*helm, "upgrade", "demo", str(chart), "--reset-then-reuse-values", "--set",
            "containerPorts.mysql=13306,config.slowQueryLog.enabled=true", "--set-json", "config.slowQueryLog.longQueryTime=0.1", *wait)
        assert sql("SELECT @@port, @@global.slow_query_log, @@global.log_output") == "13306\t1\tTABLE"
        sql("SELECT SLEEP(0.25) AS helmforge_probe")
        assert int(sql("SELECT COUNT(*) FROM mysql.slow_log WHERE sql_text LIKE 'SELECT SLEEP%helmforge_probe%'")) > 0
        assert sql("SELECT id FROM app.upgrade_probe") == "42" and pvc_uid() == uid
        run(*helm, "rollback", "demo", "1", *wait)
        assert sql("SELECT @@port, id FROM app.upgrade_probe") == "13307\t42" and pvc_uid() == uid
        print("PASS: Service connection, slow SQL capture, row and original PVC verified across upgrade and rollback")
    finally:
        run(*kubectl, "delete", "namespace", namespace, "--timeout=5m")


if __name__ == "__main__":
    verify()
