# SPDX-License-Identifier: Apache-2.0
"""Exercise an external SASL client against a single-broker release after a v1 upgrade."""
import argparse
import base64
import socket
import ssl
import secrets
import subprocess
import tempfile
import time
from pathlib import Path

from confluent_kafka import Consumer, KafkaError, KafkaException, Producer, TopicPartition
from confluent_kafka.admin import AdminClient


def verify(context, namespace, release, port, topology="single"):
    kub = ["kubectl", "--context", context, "-n", namespace]
    component = {"single": "", "combined": "-controller", "dedicated": "-broker"}[topology]
    pod = f"{release}-kafka{component}-0"
    ports = list(range(port, port + (1 if topology == "single" else 3)))
    command = kub + ["exec", "-i", pod, "-c", "kafka", "--", "/opt/helmforge/kafka/access.sh"]

    def access(*args, password=None):
        subprocess.run(command + list(args), text=True, input=password, check=True)

    with tempfile.TemporaryDirectory() as directory:
        ca = Path(directory) / "ca.pem"
        encoded_ca = subprocess.check_output(kub + ["get", "secret", "node-tls", "-o", r"jsonpath={.data.ca\.crt}"])
        ca.write_bytes(base64.b64decode(encoded_ca))
        reader, writer = secrets.token_urlsafe(32), secrets.token_urlsafe(32)
        access("password", "reader", password=reader)
        access("password", "writer", password=writer)
        access("grant-read", "reader", "orders", "orders-readers")
        access("grant-write", "writer", "orders")
        forwards = {}
        tls = ssl.create_default_context(cafile=str(ca))

        def connect_tunnel(ordinal, address):
            # kubectl can exit when Kafka closes a deliberately unauthenticated connection.
            service = f"svc/{release}-kafka-external-{ordinal}"
            deadline = time.monotonic() + 60
            while True:
                forward = forwards.get(address)
                if forward is None or forward.poll() is not None:
                    forwards[address] = subprocess.Popen(
                        kub + ["port-forward", "--address", "127.0.0.1", service, f"{address}:{address}"],
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                try:
                    with socket.create_connection(("127.0.0.1", address), timeout=4) as sock:
                        with tls.wrap_socket(sock, server_hostname="localhost"):
                            return
                except ssl.SSLCertVerificationError:
                    raise
                except OSError:
                    if time.monotonic() >= deadline:
                        raise
                    time.sleep(1)

        try:
            for ordinal, address in enumerate(ports):
                connect_tunnel(ordinal, address)
            settings = {"bootstrap.servers": f"localhost:{port}", "security.protocol": "sasl_ssl",
                        "sasl.mechanism": "SCRAM-SHA-512", "ssl.ca.location": str(ca),
                        "broker.address.family": "v4", "log_level": 0}
            def client(user, password):
                return {**settings, "sasl.username": user, "sasl.password": password}

            def publish(user, password, expected=None):
                results = []
                producer = Producer({**client(user, password), "message.timeout.ms": 8000})
                producer.produce("orders", b"after-upgrade", on_delivery=lambda err, msg: results.append(err))
                assert producer.flush(12) == 0 and len(results) == 1
                actual = results[0].code() if results[0] is not None else None
                assert actual == expected, (actual, expected)

            def authenticated_metadata(password, ordinal=0):
                address = ports[ordinal]
                deadline = time.monotonic() + 60
                while True:
                    connect_tunnel(ordinal, address)
                    config = {**client("reader", password), "bootstrap.servers": f"localhost:{address}"}
                    try:
                        return AdminClient(config).list_topics(timeout=6)
                    except KafkaException:
                        if time.monotonic() >= deadline:
                            raise
                        time.sleep(1)

            metadata = authenticated_metadata(reader)
            assert {(b.host, b.port) for b in metadata.brokers.values()} == {("localhost", p) for p in ports}
            consumer = Consumer({**client("reader", reader), "group.id": "orders-readers",
                                 "enable.auto.commit": False, "auto.offset.reset": "earliest"})
            try:
                partition = TopicPartition("orders", 0)
                assert consumer.committed([partition], timeout=10)[0].offset == 1
                consumer.assign([TopicPartition("orders", 0, 0)])
                kept = consumer.poll(15)
                assert kept and not kept.error() and kept.value() == b"kept-across-upgrade"
                publish("writer", writer)
                new = consumer.poll(15)
                assert new and not new.error() and new.value() == b"after-upgrade"
            finally:
                consumer.close()
            publish("reader", reader, KafkaError.TOPIC_AUTHORIZATION_FAILED)
            access("revoke-write", "writer", "orders")
            publish("writer", writer, KafkaError.TOPIC_AUTHORIZATION_FAILED)
            fresh = secrets.token_urlsafe(32)
            access("password", "reader", password=fresh)
            for ordinal in range(len(ports)):
                assert authenticated_metadata(fresh, ordinal).brokers
            connect_tunnel(0, port)
            errors = []
            stale = Producer({**client("reader", reader), "error_cb": lambda error: errors.append(error.code())})
            deadline = time.monotonic() + 20
            while KafkaError._AUTHENTICATION not in errors and time.monotonic() < deadline:
                stale.poll(0.5)
            assert KafkaError._AUTHENTICATION in errors, ("Expected SCRAM authentication failure", errors)
            connect_tunnel(0, port)
            def rejected_metadata_count():
                logs = subprocess.check_output(kub + ["logs", pod, "-c", "kafka"], text=True)
                return logs.count("Unexpected Kafka request of type METADATA during SASL handshake")

            before = rejected_metadata_count()
            try:
                AdminClient({**settings, "security.protocol": "ssl"}).list_topics(timeout=5)
            except KafkaException:
                deadline = time.monotonic() + 10
                while rejected_metadata_count() <= before:
                    if time.monotonic() >= deadline:
                        raise AssertionError("Broker did not report rejecting a non-SASL metadata request")
                    time.sleep(0.5)
            else:
                raise AssertionError("Non-SASL client fetched metadata")
            assert authenticated_metadata(fresh).brokers
            print("PASS: external metadata, retained record and group offset, authorized I/O, ACL denial, revocation and rotation")
        finally:
            for forward in forwards.values():
                forward.terminate()
                forward.wait(timeout=10)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("context")
    p.add_argument("namespace")
    p.add_argument("release")
    p.add_argument("port", type=int)
    args = p.parse_args()
    verify(args.context, args.namespace, args.release, args.port)
