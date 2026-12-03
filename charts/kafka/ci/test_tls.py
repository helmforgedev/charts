# SPDX-License-Identifier: Apache-2.0
"""Generate a short-lived CA and node Secret for an isolated Kafka test namespace."""
import argparse
import subprocess
import tempfile
from pathlib import Path


def install_tls(context, namespace, release, external_hosts):
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)

        def openssl(*args):
            subprocess.run(["openssl", *args], cwd=root, check=True, capture_output=True)

        openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
                "-addext", "basicConstraints=critical,CA:TRUE",
                "-addext", "keyUsage=critical,keyCertSign,cRLSign", "-subj", "/CN=kafka-test-ca", "-keyout", "ca.key", "-out", "ca.crt")
        openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=kafka-node",
                "-keyout", "node.key", "-out", "node.csr")
        suffix = f"{namespace}.svc.cluster.local"
        prefix = f"{release}-kafka"
        names = [f"{prefix}.{suffix}", *external_hosts]
        for role in ("", "-controller", "-broker"):
            names.append(f"*.{prefix}{role}-headless.{suffix}")
        san = ",".join("DNS:" + host for host in names)
        (root / "extensions").write_text(
            f"basicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth,clientAuth\nsubjectAltName={san}\n"
        )
        openssl("x509", "-req", "-in", "node.csr", "-CA", "ca.crt", "-CAkey", "ca.key",
                "-CAcreateserial", "-days", "2", "-extfile", "extensions", "-out", "node.crt")
        (root / "node.pem").write_bytes((root / "node.key").read_bytes() + (root / "node.crt").read_bytes())
        subprocess.run(["kubectl", "--context", context, "-n", namespace, "create", "secret",
                        "generic", "node-tls", "--from-file=node.pem", "--from-file=ca.crt"],
                       cwd=root, check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("context")
    parser.add_argument("namespace")
    parser.add_argument("release")
    parser.add_argument("external_hosts", nargs="*")
    args = parser.parse_args()
    install_tls(args.context, args.namespace, args.release, args.external_hosts)
