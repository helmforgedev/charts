# SPDX-License-Identifier: Apache-2.0
"""Run the published-chart to secure-chart migration against the HelmForge lab."""
import argparse
import json
import subprocess
import tempfile
import uuid
from pathlib import Path

from secure_upgrade_client import verify
from test_tls import install_tls

CONTEXT = "k3d-helmforge-tests-wsl"
CHART = Path(__file__).resolve().parents[1]


def main(topology, port):
    namespace = "hf-kafka-upgrade-" + uuid.uuid4().hex[:8]
    kub = ["kubectl", "--context", CONTEXT, "-n", namespace]
    helm = ["--kube-context", CONTEXT, "-n", namespace, "--wait", "--timeout", "6m"]
    cluster = topology != "single"
    role = {"single": "", "combined": "-controller", "dedicated": "-broker"}[topology]
    pod = f"demo-kafka{role}-0"
    topology_flags = ["--set", "architecture=cluster"] if cluster else []
    if topology == "combined":
        topology_flags += ["--set", "cluster.brokers.replicaCount=0"]
    broker = kub + ["exec", "-i", pod, "-c", "kafka", "--"]
    server = ["--bootstrap-server", "localhost:9092"]

    def run(args, **kwargs):
        return subprocess.run(args, text=True, check=True, **kwargs)

    def uid(kind, name):
        return subprocess.check_output(kub + ["get", kind, name, "-o", "jsonpath={.metadata.uid}"], text=True)

    def stop_for_protocol_change():
        if not cluster:
            return
        workloads = ["demo-kafka-controller"]
        if topology == "dedicated":
            workloads.insert(0, "demo-kafka-broker")
        for name in workloads:
            run(kub + ["scale", "statefulset", name, "--replicas=0"])
            selector = "app.kubernetes.io/instance=demo,app.kubernetes.io/component=" + name.rsplit("-", 1)[1]
            run(kub + ["wait", "--for=delete", "pod", "-l", selector, "--timeout=5m"])

    run(["kubectl", "--context", CONTEXT, "create", "namespace", namespace])
    try:
        run(["helm", "install", "demo", "kafka", "--repo", "https://repo.helmforge.dev", "--version", "1.5.4", *topology_flags, *helm],
            stdout=subprocess.DEVNULL)
        run(broker + ["/opt/kafka/bin/kafka-topics.sh", *server, "--create", "--topic", "orders",
                      "--partitions", "1", "--replication-factor", "3" if cluster else "1"])
        run(broker + ["/opt/kafka/bin/kafka-console-producer.sh", *server, "--topic", "orders"],
            input="kept-across-upgrade\n")
        read = run(broker + ["/opt/kafka/bin/kafka-console-consumer.sh", *server, "--topic", "orders",
                             "--group", "orders-readers", "--from-beginning", "--max-messages", "1",
                             "--timeout-ms", "20000"], capture_output=True)
        assert "kept-across-upgrade" in read.stdout
        def pvc_ids():
            data = json.loads(subprocess.check_output(kub + ["get", "pvc", "-o", "json"]))
            return {i["metadata"]["name"]: i["metadata"]["uid"] for i in data["items"]}
        old_pvcs, old_pod = pvc_ids(), uid("pod", pod)
        assert len(old_pvcs) == {"single": 1, "combined": 3, "dedicated": 6}[topology]
        stop_for_protocol_change()
        install_tls(CONTEXT, namespace, "demo", ["localhost"])
        with tempfile.TemporaryDirectory() as folder:
            values = Path(folder) / "values.json"
            values.write_text(json.dumps({
                "extraEnv": [{"name": "KAFKA_CONFIG_FILE", "value": "/tmp/upgrade-server.properties"}],
                "security": {"mode": "scram", "tlsSecret": "node-tls"},
                "externalAccess": {"enabled": True, "type": "NodePort", "port": 19095,
                                   "endpoints": [{"host": "localhost", "port": port + i} for i in range(3 if cluster else 1)]},
                "networkPolicy": {"externalPeers": [{"ipBlock": {"cidr": "0.0.0.0/0"}}]},
            }))
            run(["helm", "upgrade", "demo", str(CHART), "-f", str(values), *topology_flags, *helm], stdout=subprocess.DEVNULL)
        assert pvc_ids() == old_pvcs
        assert uid("pod", pod) != old_pod
        verify(CONTEXT, namespace, "demo", port, topology)
        stop_for_protocol_change()
        run(["helm", "rollback", "demo", "1", *helm], stdout=subprocess.DEVNULL)
        assert pvc_ids() == old_pvcs
        records = run(broker + ["/opt/kafka/bin/kafka-console-consumer.sh", *server, "--topic", "orders",
                                "--from-beginning", "--max-messages", "2", "--timeout-ms", "30000"],
                      capture_output=True)
        assert records.stdout.splitlines() == ["kept-across-upgrade", "after-upgrade"], records.stdout
        print("PASS: rollback to chart 1.5.4 retained the original PVCs and both acknowledged records")
    finally:
        run(["kubectl", "--context", CONTEXT, "delete", "namespace", namespace, "--timeout=5m"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--topology", choices=["single", "combined", "dedicated"], default="single")
    parser.add_argument("--port", type=int, default=32191)
    args = parser.parse_args()
    main(args.topology, args.port)
