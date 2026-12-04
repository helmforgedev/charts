# SPDX-License-Identifier: Apache-2.0
"""Test the published Keycloak 3.1.1 upgrade and rollback on the HelmForge k3d lab."""
import json
import re
import secrets
import ssl
import subprocess
import tempfile
import uuid
from contextlib import contextmanager
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen

CHART = Path(__file__).resolve().parents[1]
CONTEXT = "k3d-helmforge-tests-wsl"


@contextmanager
def forward(kub, port):
    process = subprocess.Popen(kub + ["port-forward", "--address=127.0.0.1", "svc/demo-keycloak", f":{port}"],
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    try:
        line = process.stdout.readline()
        match = re.search(r"127\.0\.0\.1:(\d+)", line)
        if not match:
            raise RuntimeError("Failed to forward the application Service")
        yield match[1]
    finally:
        process.terminate()
        process.wait(timeout=20)


def run():
    # Exercise schema errors through Helm before creating any cluster resources.
    for overrides, field in [
        ({"https": {"enabled": True}}, "/https/existingSecret"),
        ({"realmImport": {"enabled": True, "existingSecret": "private", "existingConfigMap": "public"}},
         "/realmImport/existingConfigMap"),
        ({"realmImport": {"enabled": True, "existingSecret": "private", "files": {"realm.json": "{}"}}},
         "/realmImport/files"),
    ]:
        result = subprocess.run(["helm", "template", "schema-check", str(CHART), "--set-json", json.dumps(overrides)],
                                capture_output=True, text=True)
        if result.returncode == 0 or field not in result.stderr:
            raise RuntimeError(f"Expected Helm schema failure at {field}: {result.stderr}")
    ns = "hf-kc-upgrade-" + uuid.uuid4().hex[:8]
    kub = ["kubectl", "--context", CONTEXT, "-n", ns]
    helm = ["helm", "--kube-context", CONTEXT, "-n", ns]
    wait = ["--wait", "--timeout", "8m"]
    pwd = secrets.token_urlsafe(32)
    client_secret = secrets.token_urlsafe(32)

    def get_json(*args):
        return json.loads(subprocess.check_output(kub + ["get", *args, "-o", "json"]))

    def pvc_ids():
        return {v["metadata"]["name"]: v["metadata"]["uid"] for v in get_json("pvc")["items"]}

    def access(url, realm, ctx=None):
        data = (dict(grant_type="password", client_id="admin-cli", username="admin", password=pwd)
                if realm == "master" else dict(grant_type="client_credentials", client_id="worker", client_secret=client_secret))
        with urlopen(url + "/realms/" + realm + "/protocol/openid-connect/token", urlencode(data).encode(),
                     context=ctx, timeout=20) as response:
            return json.load(response)["access_token"]

    def secret(name, fields):
        spec = dict(apiVersion="v1", kind="Secret", metadata=dict(name=name), stringData=fields)
        subprocess.run(kub + ["apply", "-f", "-"], input=json.dumps(spec), text=True, check=True)

    subprocess.run(kub + ["create", "namespace", ns], check=True)
    try:
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            ca, key = d / "tls.crt", d / "tls.key"
            subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                            "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost,IP:127.0.0.1",
                            "-keyout", str(key), "-out", str(ca)], capture_output=True, check=True)
            secret("serving", {"tls.crt": ca.read_text(), "tls.key": key.read_text()})
            secret("bootstrap", {"admin-username": "admin", "admin-password": pwd})
            client = dict(clientId="worker", serviceAccountsEnabled=True, publicClient=False, secret=client_secret)
            secret("private-realm", {"private-realm.json": json.dumps(dict(realm="private", enabled=True, clients=[client]))})
            old = d / "old.json"
            old.write_text(json.dumps(dict(mode="production", hostname=dict(hostname="http://localhost"),
                           admin=dict(existingSecret="bootstrap"), postgresql=dict(enabled=True,
                           auth=dict(password=secrets.token_urlsafe(32), postgresPassword=secrets.token_urlsafe(32))))), encoding="utf8")
            subprocess.run(helm + ["install", "demo", "keycloak", "--repo", "https://repo.helmforge.dev",
                                   "--version", "3.1.1", "-f", str(old), *wait], stdout=subprocess.DEVNULL, check=True)
            identities = pvc_ids()
            assert identities
            with forward(kub, 8080) as port:
                base = "http://127.0.0.1:" + port
                token = access(base, "master")
                payload = dict(realm="retained", enabled=True, clients=[client])
                req = Request(base + "/admin/realms", json.dumps(payload).encode(),
                              {"Authorization": "Bearer " + token, "Content-Type": "application/json"})
                with urlopen(req, timeout=20) as response:
                    assert response.status == 201
                assert access(base, "retained")
            new = d / "new.json"
            new.write_text(json.dumps(dict(https=dict(enabled=True, existingSecret="serving", port=18443),
                           service=dict(port=9443), hostname=dict(hostname="https://localhost:9443"),
                           realmImport=dict(enabled=True, existingSecret="private-realm"))), encoding="utf8")
            subprocess.run(helm + ["upgrade", "demo", str(CHART), "--reset-then-reuse-values", "-f", str(new), *wait],
                           stdout=subprocess.DEVNULL, check=True)
            assert pvc_ids() == identities
            ctx = ssl.create_default_context(cafile=str(ca))
            with forward(kub, 9443) as port:
                base = "https://127.0.0.1:" + port
                for realm in ("private", "retained"):
                    assert access(base, realm, ctx)
                    with urlopen(base + f"/realms/{realm}/.well-known/openid-configuration", context=ctx, timeout=20) as resp:
                        assert json.load(resp)["issuer"] == f"https://localhost:9443/realms/{realm}"
            db = get_json("statefulset", "demo-postgresql")
            assert any("postgres:18." in c["image"] for c in db["spec"]["template"]["spec"]["containers"])
            subprocess.run(helm + ["rollback", "demo", "1", *wait], stdout=subprocess.DEVNULL, check=True)
            with forward(kub, 8080) as port:
                assert access("http://127.0.0.1:" + port, "retained")
            assert pvc_ids() == identities
            print("PASS: existing realm, client credentials and PVC retained across upgrade and rollback; "
                  "private realm imported, trusted HTTPS discovery and token issuance verified")
    finally:
        subprocess.run(kub + ["delete", "namespace", ns, "--timeout=5m"], check=True)


if __name__ == "__main__":
    run()
