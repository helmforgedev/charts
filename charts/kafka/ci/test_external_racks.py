# SPDX-License-Identifier: Apache-2.0
"""Verify a preinstalled three-zone k3d profile from a Docker client outside Kubernetes."""
import argparse
import base64
import json
import os
import re
import secrets
import subprocess
import tempfile
from pathlib import Path


def verify(args):
    kub = ["kubectl", "--context", args.context, "-n", args.namespace]
    pods = json.loads(subprocess.check_output(kub + ["get", "pods", "-o", "json"]))["items"]
    brokers = [p for p in pods if p["metadata"]["labels"].get("app.kubernetes.io/component") == "broker"
               and p["metadata"]["labels"].get("app.kubernetes.io/instance") == args.release]
    assert len(brokers) == 3
    endpoints, rack_by_id = [], {}
    for pod in brokers:
        name = pod["metadata"]["name"]
        node = json.loads(subprocess.check_output(kub + ["get", "node", pod["spec"]["nodeName"], "-o", "json"]))
        zone = node["metadata"]["labels"]["topology.kubernetes.io/zone"]
        config = subprocess.check_output(kub + ["exec", name, "-c", "kafka", "--", "cat", "/tmp/server.properties"],
                                         text=True)
        props = dict(line.split("=", 1) for line in config.splitlines() if "=" in line)
        assert props["broker.rack"] == zone == pod["metadata"]["labels"]["topology.kubernetes.io/zone"]
        rack_by_id[props["node.id"]] = zone
        endpoints += [v.removeprefix("EXTERNAL://") for v in props["advertised.listeners"].split(",")
                      if v.startswith("EXTERNAL://")]
    assert len(set(rack_by_id.values())) == len(set(endpoints)) == 3
    pod = brokers[0]["metadata"]["name"]
    execute = kub + ["exec", "-i", pod, "-c", "kafka", "--"]
    topic = "rack-check-" + secrets.token_hex(4)
    user = topic
    bootstrap = f'{pod}.{args.release}-kafka-broker-headless.{args.namespace}.svc.cluster.local:9094'
    cmd = execute + ["/opt/kafka/bin/kafka-topics.sh", "--bootstrap-server", bootstrap,
                     "--command-config", "/opt/helmforge/kafka/node-client.properties", "--topic", topic]
    subprocess.run(cmd + ["--create", "--partitions", "3", "--replication-factor", "3"], check=True)
    describe = subprocess.check_output(cmd + ["--describe"], text=True)
    partitions = re.findall(r"Replicas:\s*([\d,]+)\s+Isr:\s*([\d,]+)", describe, re.I)
    assert len(partitions) == 3, describe
    for replicas, isr in partitions:
        assert len({rack_by_id[i] for i in replicas.split(",")}) == 3
        assert set(replicas.split(",")) == set(isr.split(","))
    password = secrets.token_urlsafe(32)
    access = execute + ["/opt/helmforge/kafka/access.sh"]
    subprocess.run(access + ["password", user], input=password, text=True, check=True)
    subprocess.run(access + ["grant-write", user, topic], check=True)
    subprocess.run(access + ["grant-read", user, topic, user], check=True)
    with tempfile.TemporaryDirectory() as d:
        root = Path(d)
        ca = subprocess.check_output(kub + ["get", "secret", "node-tls", "-o", "jsonpath={.data.ca\\.crt}"])
        (root / "ca.crt").write_bytes(base64.b64decode(ca))
        (root / "client.properties").write_text(
            "security.protocol=SASL_SSL\nsasl.mechanism=SCRAM-SHA-512\n"
            "ssl.truststore.type=PEM\nssl.truststore.location=/client/ca.crt\n"
            f'sasl.jaas.config=org.apache.kafka.common.security.scram.ScramLoginModule required username="{user}" password="{password}";\n'
        )
        docker = ["docker", "run", "--rm", "-i", "--network", args.network, "--mount",
                  f"type=bind,source={root},target=/client,readonly"]
        if hasattr(os, "getuid"):
            docker += ["--user", str(os.getuid())]
        def client(tool, options, data=None):
            return subprocess.check_output(docker + ["--entrypoint", f"/opt/kafka/bin/{tool}.sh",
                                                     "apache/kafka:4.4.0", *options], input=data, text=True,
                                           timeout=120)
        for endpoint in endpoints:
            metadata = client("kafka-broker-api-versions", ["--bootstrap-server", endpoint, "--command-config",
                                                           "/client/client.properties"])
            assert all(host in metadata for host in endpoints), metadata
        client("kafka-console-producer", ["--bootstrap-server", endpoints[0], "--producer.config",
                                         "/client/client.properties", "--topic", topic], "outside-cluster\n")
        message = client("kafka-console-consumer", ["--bootstrap-server", endpoints[-1], "--consumer.config",
                         "/client/client.properties", "--topic", topic, "--group", user, "--from-beginning",
                         "--max-messages", "1", "--timeout-ms", "30000"])
        assert "outside-cluster" in message.splitlines(), repr(message)
    print(f"PASS: {endpoints}; broker racks {rack_by_id}; three fully replicated partitions; external TLS produce/consume")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("context", "namespace", "release", "network"):
        p.add_argument(key)
    verify(p.parse_args())
