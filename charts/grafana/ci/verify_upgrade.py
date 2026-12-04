# SPDX-License-Identifier: Apache-2.0
"""Verify published-chart migration and private provisioning in the HelmForge k3d lab."""
import base64
import json
import re
import subprocess
import uuid
from contextlib import contextmanager
from pathlib import Path
from urllib.parse import parse_qs, urlparse
from urllib.request import HTTPRedirectHandler, Request, build_opener
from urllib.error import HTTPError

CHART = Path(__file__).resolve().parents[1]
CONTEXT = "k3d-helmforge-tests-wsl"


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


@contextmanager
def forward(kub):
    process = subprocess.Popen(kub + ["port-forward", "--address=127.0.0.1", "svc/demo-grafana", ":80"],
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    try:
        first = process.stdout.readline()
        match = re.search(r"127\.0\.0\.1:(\d+)", first)
        if not match:
            raise RuntimeError(f"Failed to open port forward: {first}")
        yield "http://127.0.0.1:" + match[1]
    finally:
        process.terminate()
        process.wait(timeout=15)


def verify():
    namespace = "hf-grafana-migration-" + uuid.uuid4().hex[:8]
    kub = ["kubectl", "--context", CONTEXT, "-n", namespace]
    helm = ["helm", "--kube-context", CONTEXT, "-n", namespace]
    wait = ["--wait", "--timeout", "5m"]

    def read(*args):
        return subprocess.check_output([*kub, *args], text=True).strip()

    def resource(kind, name):
        return json.loads(read("get", kind, name, "-o", "json"))

    invalid = subprocess.run(["helm", "template", "demo", str(CHART), "-f", str(CHART / "ci/private-values.yaml"),
                              "--set-string", "oauth.existingSecret="], text=True, capture_output=True)
    assert invalid.returncode and "schema" in invalid.stderr and "existingSecret" in invalid.stderr, invalid.stderr

    subprocess.run(kub + ["create", "namespace", namespace], check=True)
    try:
        subprocess.run(helm + ["install", "demo", "grafana", "--repo", "https://repo.helmforge.dev",
                               "--version", "1.0.0", *wait], check=True, stdout=subprocess.DEVNULL)
        secret = resource("secret", "demo-grafana-admin")["data"]
        basic = base64.b64encode(base64.b64decode(secret["admin-user"]) + b":" +
                                 base64.b64decode(secret["admin-password"])).decode()
        pvc = resource("pvc", "demo-grafana")["metadata"]["uid"]

        def api(url, path, payload=None):
            data = None if payload is None else json.dumps(payload).encode()
            req = Request(url + path, data=data, headers={"Authorization": "Basic " + basic,
                                                         "Content-Type": "application/json"})
            with build_opener(NoRedirect()).open(req, timeout=15) as response:
                return json.load(response)

        with forward(kub) as url:
            api(url, "/api/dashboards/db", {"dashboard": {"uid": "migration-proof", "title": "Retained dashboard",
                                                         "schemaVersion": 41, "panels": []}})
        subprocess.run(kub + ["apply", "-f", str(CHART / "ci/fixtures/private-values.yaml")], check=True)
        subprocess.run(helm + ["upgrade", "demo", str(CHART), "--reset-then-reuse-values",
                               "-f", str(CHART / "ci/private-values.yaml"), *wait],
                       check=True, stdout=subprocess.DEVNULL)
        assert resource("deploy", "demo-grafana")["spec"]["template"]["spec"]["enableServiceLinks"] is False
        with forward(kub) as url:
            assert api(url, "/api/dashboards/uid/migration-proof")["dashboard"]["title"] == "Retained dashboard"
            ds = api(url, "/api/datasources/uid/private-prometheus")
            assert ds["secureJsonFields"]["basicAuthPassword"] and ds["basicAuth"]
            contacts = api(url, "/api/v1/provisioning/contact-points")
            assert any(contact["uid"] == "private-webhook" for contact in contacts)
            try:
                api(url, "/login/generic_oauth")
            except HTTPError as redirect:
                assert redirect.code == 302
                target = urlparse(redirect.headers["Location"])
                query = parse_qs(target.query)
                assert target.hostname == "login.example.test" and query["client_id"] == ["grafana-ci"]
                assert query["code_challenge_method"] == ["S256"] and query["code_challenge"]
                assert query["redirect_uri"] == ["https://grafana.example.test/login/generic_oauth"]
            else:
                raise AssertionError("Missing OAuth authorization redirect")
        subprocess.run(helm + ["rollback", "demo", "1", *wait], check=True, stdout=subprocess.DEVNULL)
        assert resource("pvc", "demo-grafana")["metadata"]["uid"] == pvc
        assert resource("secret", "demo-grafana-admin")["data"] == secret
        with forward(kub) as url:
            assert api(url, "/api/dashboards/uid/migration-proof")["dashboard"]["uid"] == "migration-proof"
        print("PASS: SQLite dashboard, PVC and administrator credentials retained across upgrade and rollback; "
              "private datasource and contact point provisioned and OAuth redirect used S256 PKCE")
    finally:
        subprocess.run(kub + ["delete", "namespace", namespace, "--timeout=5m"], check=True)


if __name__ == "__main__":
    verify()
