# SPDX-License-Identifier: Apache-2.0
"""Verify cached notifications, HTTP limits, and rollback from ntfy chart 1.8.1 on k3d."""
import argparse
import json
import secrets
import re
import subprocess
import time
import uuid
from contextlib import contextmanager
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

chart = Path(__file__).resolve().parents[1]
namespace = "hf-ntfy-upgrade-" + uuid.uuid4().hex[:8]
context = "k3d-helmforge-tests-wsl"
kubectl = ["kubectl", "--context", context, "-n", namespace]
helm = ["helm", "--kube-context", context, "-n", namespace]
wait = ["--wait", "--timeout", "5m"]


@contextmanager
def forward():
    proc = subprocess.Popen(kubectl + ["port-forward", "svc/probe", ":80", "--address=127.0.0.1"],
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    try:
        match = re.search(r"127\.0\.0\.1:(\d+)", proc.stdout.readline())
        if not match:
            raise RuntimeError("Failed to forward the ntfy Service")
        yield "http://127.0.0.1:" + match[1] + "/upgrade-probe"
    finally:
        proc.terminate()
        proc.wait(timeout=15)


def send(url, message):
    req = Request(url, message.encode(), headers={"Content-Type": "text/plain"})
    with urlopen(req, timeout=10) as response:
        return json.load(response)["id"]


def cached(url):
    with urlopen(url + "/json?poll=1&since=all", timeout=10) as response:
        return {json.loads(line)["id"] for line in response if line.strip()}


def pvc_uids():
    data = subprocess.check_output(kubectl + ["get", "pvc", "-o", "json"])
    return {item["metadata"]["name"]: item["metadata"]["uid"] for item in json.loads(data)["items"]}


def verify(postgresql=False):
    subprocess.run(kubectl + ["create", "namespace", namespace], check=True)
    try:
        backend = ["--set", "postgresql.enabled=true,postgresql.auth.password=" + secrets.token_hex(24)] if postgresql else []
        subprocess.run(helm + ["install", "demo", "ntfy", "--repo", "https://repo.helmforge.dev", "--version",
                               "1.8.1", "--set", "fullnameOverride=probe", *backend, *wait], check=True, stdout=subprocess.DEVNULL)
        uids = pvc_uids()
        assert uids and (not postgresql or len(uids) >= 2)
        with forward() as url:
            first = send(url, "before upgrade")
            assert first in cached(url)
        subprocess.run(helm + ["upgrade", "demo", str(chart), "--reset-then-reuse-values", "--set",
                               "ntfy.visitorRequests.enabled=true,ntfy.visitorRequests.burst=4,ntfy.visitorRequests.replenishSeconds=1",
                               *wait], check=True, stdout=subprocess.DEVNULL)
        with forward() as url:
            assert first in cached(url) and pvc_uids() == uids
            second = send(url, "after upgrade")
            for _ in range(10):
                try:
                    send(url, "burst probe")
                except HTTPError as err:
                    if err.code != 429 or json.load(err)["code"] != 42901:
                        raise
                    break
            else:
                raise RuntimeError("Request burst did not produce HTTP 429")
            time.sleep(2)
            assert second in cached(url)
        subprocess.run(helm + ["rollback", "demo", "1", *wait], check=True, stdout=subprocess.DEVNULL)
        with forward() as url:
            assert {first, second} <= cached(url) and pvc_uids() == uids
        print("PASS: retained notifications and PVC, request throttling, replenishment and rollback")
    finally:
        subprocess.run(kubectl + ["delete", "namespace", namespace, "--timeout=5m"], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--postgresql", action="store_true", help="Use bundled PostgreSQL instead of SQLite")
    verify(parser.parse_args().postgresql)
