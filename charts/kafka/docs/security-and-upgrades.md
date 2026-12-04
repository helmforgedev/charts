# Kafka security, access and upgrades

## Upgrading from chart 1.x

This major release keeps Apache Kafka at 4.4.0. The KRaft metadata format, StatefulSet names,
PVC names and broker IDs stay the same for a given release and topology. Preserve the release
name, namespace, replica counts, cluster ID and controller directory IDs during the upgrade.

- **Bootstrap Service.** Only `ClusterIP` is supported. Replace previous `NodePort` or
  `LoadBalancer` values with authenticated per-broker endpoints. Reserve DNS names and ports
  before the cutover.
- **Network isolation.** The default policy permits same-namespace clients and scrapers.
  Add approved peers for cross-namespace clients and monitoring and allow additional egress
  for custom init containers, NodeLocal DNS or private mirrors. Enforcement requires a compatible CNI.
- **Pod runtime.** Root filesystems are read-only. The chart mounts writable storage at
  `/tmp` and `/opt/kafka/logs`. Service links are disabled. Check custom mounts for conflicts,
  supply writable paths explicitly and update integrations that rely on Service environment variables.
- **Protocol change.** Internal plaintext remains available for staging. Switching to SCRAM changes
  both the client protocol and quorum transport. Schedule a maintenance window for this change.

1. Export the release values and manifest. Record the Kafka cluster ID, controller directory IDs,
   topic partition assignments, consumer group offsets, PVC UIDs and storage class. Verify a
   restorable backup or storage snapshot. Keep the KRaft identity Secret with it.
2. Install the new chart with `security.mode: plaintext` and reviewed networking values to stage
   the new Pod templates. Verify your existing applications can still produce and consume.
3. Prepare the node TLS Secret and application credentials, DNS records and client trust bundles.
   Pause producers and consumers. Record the last acknowledged record and committed group offset.
4. For a multi-node protocol cutover, stop **all** Kafka nodes before restarting any with TLS.
   First verify StatefulSet PVC retention on scale-down is `Retain` (the Kubernetes default)
   and that every data directory uses a bound PVC. Scale dedicated brokers to zero, then controllers
   to zero, and wait for their Pods to terminate. In combined mode scale the combined StatefulSet.
   For single-broker mode the Helm upgrade replaces the only Pod.
5. Run `helm upgrade` with the complete reviewed values, the original replica counts and
   `security.mode: scram`. The chart formats only empty data directories. Register application
   identities and ACLs through the authenticated internal listener before resuming client traffic.
6. Fetch metadata over TLS, verify quorum and ISR, read the retained record, check committed
   group offsets and produce a new acknowledged record. Check every advertised external endpoint.

For rollback, pause clients, verify retained PVCs and stop the entire cluster before reverting
internal protocols. Restore the previous Helm revision and client configuration together.
Keep the same KRaft identity. SCRAM records and ACLs persist in Kafka metadata. A plaintext
release without an authorizer will not enforce them. Recheck network isolation before resuming.
A chart rollback cannot restore deleted storage.

## TLS and SCRAM identities

Set `runtime: jvm`, `security.mode: scram` and `security.tlsSecret` to the name of an existing
Secret in the release namespace. The Secret contains two files:

- `ca.crt` is the PEM bundle trusted for internal and controller connections.
- `node.pem` is an unencrypted PKCS#8 private key followed by its certificate chain. Issue
  the certificate for both TLS server and client authentication. The default subject DN is
  `CN=kafka-node`. Set `security.nodePrincipal` to the matching CN-only distinguished name.

The chart mounts this node identity on Kafka Pods. Restrict access to the Secret and to
`pods/exec` on these Pods. Every holder of this node key can administer Kafka. Distribute
only the public CA bundle and individual SASL credentials to applications. An external
secret manager can deliver the Kubernetes Secrets. Helm values contain Secret names only.

Include the client bootstrap Service FQDN, the Pod DNS names under the applicable
single-broker, controller and broker headless Services, and every external advertised
hostname in the certificate SANs. For example, for release `demo` in namespace `streaming`,
the broker wildcard SAN is `*.demo-kafka-broker-headless.streaming.svc.cluster.local`.
Use IP SANs when advertising IP addresses. Update SANs before scaling or changing names.
Install overlapping CA trust before rotating the issuing CA; replace the Secret and roll
nodes in quorum-safe order, then remove the retired CA after all clients have moved.

The CLIENT and EXTERNAL listeners use SASL_SSL with SCRAM-SHA-512. INTERNAL and CONTROLLER
use mutual TLS. Kafka's StandardAuthorizer denies operations without an ACL. The node
certificate principal is a superuser. The authenticated internal listener allows operators
to register the first application after startup on both new and previously formatted PVCs.

## Granting, rotating and revoking access

Create each application's password in its own Secret using a random unpadded base64url
string of at least 24 characters. The operator owns this Secret. Run the following commands
against a **broker-capable** Pod. The example assumes Bash and an existing topic
named `orders`. Kafka's Admin CLI can create topics using the mounted `node-client.properties`
and the broker's full DNS name on the INTERNAL port.

```bash
set -eo pipefail
namespace=streaming
broker=demo-kafka-broker-0
access=/opt/helmforge/kafka/access.sh
kubectl -n "$namespace" get secret orders-reader -o jsonpath='{.data.password}' |
  base64 -d | kubectl -n "$namespace" exec -i "$broker" -c kafka -- "$access" password reader
kubectl -n "$namespace" exec "$broker" -c kafka -- "$access" grant-read reader orders orders-readers
kubectl -n "$namespace" exec "$broker" -c kafka -- "$access" grant-write writer orders
```

Register the writer password the same way. The password command also rotates an existing
credential. A Secret update alone does not change the SCRAM record in Kafka. For a cutover
without a shared-password window, register a second identity, grant its ACLs, move clients
and revoke the old identity. The grants use literal topic and group names. Write access
covers Write and Describe. Read access covers Read and Describe on the topic and Read on
the group. `revoke-write USER TOPIC` and `revoke-read USER TOPIC GROUP` remove the matching
permissions. Group ACLs are shared across topics for the same principal and group.
`delete-user USER` removes SCRAM credentials. Revoke associated ACLs before reusing a name.
Reconnect clients when testing revocation or password rotation.

Client properties use `security.protocol=SASL_SSL`, `sasl.mechanism=SCRAM-SHA-512`,
a SCRAM login module with the application's username and password, and a truststore containing
the public CA. Keep hostname verification enabled. Store the complete client properties in an
application-only Secret. JVM clients can read a PEM CA from `ssl.truststore.location` with
`ssl.truststore.type=PEM`.

## External addresses and rack placement

Set one endpoint per broker ordinal. Ordinal zero uses the first entry, including in
combined mode. Each Service selects exactly one StatefulSet Pod. For a LoadBalancer,
point each advertised hostname at its own Service and configure TLS passthrough.
For NodePort, reserve one distinct port per ordinal within the cluster's NodePort range.
`externalTrafficPolicy: Local` preserves source addresses and requires sending traffic to
a node hosting that broker. `Cluster` allows forwarding across nodes; account for source NAT
when defining allowed peers. Validate all addresses returned in Kafka metadata from the
client network. The bootstrap hostname alone tests a single route.

```yaml
externalAccess:
  enabled: true
  type: LoadBalancer
  port: 9095
  externalTrafficPolicy: Local
  endpoints:
    - {host: kafka-0.example.com, port: 9095}
    - {host: kafka-1.example.com, port: 9095}
    - {host: kafka-2.example.com, port: 9095}
networkPolicy:
  externalPeers:
    - ipBlock: {cidr: 192.0.2.0/24}
  clientPeers:
    - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: applications}}
      podSelector: {matchLabels: {app: orders}}
  metricsPeers:
    - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: monitoring}}
```

With `rackAwareness.enabled=true`, each broker takes `broker.rack` from the scheduled
Pod's `rackAwareness.podLabel` (default `topology.kubernetes.io/zone`). Kubernetes 1.35
can propagate the node zone onto Pods. On older clusters provide a trusted admission or
placement mechanism that sets a correct Pod label. A missing label stops startup. No
node-reading RBAC or Kubernetes API token is needed. Use topology spread constraints per
role across three actual zones and replication factor three. Enabling rack awareness does
not reassign existing partition replicas; inspect assignments and plan reassignments.
See the [production values](../examples/cluster-production.yaml) for resource sizing inputs.

## Migration evidence

The maintenance-window procedure was exercised on k3d with the published 1.5.4 chart and
Kafka 4.4.0. All three topologies retained their PVC identities, a pre-upgrade record and
the original committed consumer-group offset. New authenticated connections accepted the
rotated password and rejected the old password. A reader could consume but could not write;
removing the writer ACL blocked a fresh write. Each topology retained both acknowledged records and its original
PVCs after rollback to chart 1.5.4.

A separate cluster with three labeled lab nodes reported three distinct Kafka racks.
All three partitions had replicas in all three racks and three in-sync replicas. A Docker
client outside Kubernetes fetched metadata through each NodePort, produced through one
endpoint and consumed through another. Cloud-provider routing and failure domains must be
verified in the target infrastructure.

## Reproducing validation

Run the repository's full chart and contract gates for `kafka`. For the authenticated
upgrade test, use Python with `confluent-kafka`, OpenSSL, Helm and kubectl in an isolated
k3d context. Run `python ci/test_secure_upgrade.py` from the chart directory. The test
creates a temporary namespace, installs the published 1.5.4 chart, writes a record and
commits an offset, upgrades, tests external SCRAM access, authorization and rotation, and
deletes its test namespace. Use `--topology single`, `--topology combined` or
`--topology dedicated`. The first NodePort defaults to 32191; set `--port` to select
another free base. A three-broker topology needs three consecutive free NodePorts.
The probe also rolls back to 1.5.4 and reads records acknowledged before and after the upgrade.

For the multi-zone external check, use the [three-zone example](../examples/external-zones.yaml)
with a trusted node certificate and three labeled worker nodes. In k3d, set the advertised
hostnames to addresses routable from the Docker bridge and include them in the certificate.
The fixture generator accepts extra DNS names after the release name:
`python ci/test_tls.py CONTEXT NAMESPACE RELEASE HOST ...`. Install into a disposable
namespace with the TLS Secret named `node-tls`. Run
`python ci/test_external_racks.py CONTEXT NAMESPACE RELEASE DOCKER_NETWORK` from the chart
directory. The probe creates an application identity, ACLs and a replicated topic. It checks
the live Kafka rack against each node zone, verifies ISR membership, queries all advertised
brokers and exchanges a record from a Docker client on the named network. Delete the test
namespace after verification. Production deployment also requires an endpoint check from
the actual client network through its DNS, firewall and cloud load balancer.
