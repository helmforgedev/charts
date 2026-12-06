# Operating Omnigraph on Kubernetes

## First installation

A local claim starts with the chart's minimal bundle unless
`bootstrap.existingConfigMap` points to a different bundle. Supply
`cluster.yaml` and reference its companion files by name. Use ordinary
ConfigMap keys for files. Apply larger or nested bundles after installation
through the authenticated server CLI. Keep the bootstrap actor listed in the
cluster policy and in the token map.

The init container checks the completion marker before applying any bundle.
When startup is interrupted after the root has been written, inspect the
applied ledger and retained ownership before taking any recovery action. A
populated root with uncertain bootstrap is intentionally halted. To adopt a
verified, already-applied root, disable bootstrap and provide its matching
Secret. The chart-generated Secret is retained when Helm stops rendering it.
Back up the token map before a recovery or credential migration and confirm
the referenced Secret exists before changing the release.

## Object storage

Initialize the S3 root with the matching upstream CLI while no server owns it.
Wait for the direct apply to converge and release admission. Install the chart
with `storage.type=s3`, `bootstrap.enabled=false`, and an existing bearer
Secret. Supply the region and applied URI. Set a custom endpoint and path style
for compatible storage when required. Plain HTTP is for a trusted lab.

An S3 credential Secret uses `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`,
and optionally `AWS_SESSION_TOKEN`. For workload identity, omit that Secret
and bind access to the release ServiceAccount using your provider's identity
integration. Test conditional object writes, contention handling, and IAM
restrictions on the actual provider before relying on it.

## Rotation and replacement

Roll the Deployment after changing the bearer map or credential references.
An actor needs both a token and an applied policy grant. Keep a working
operator identity while rotating credentials and validate a graph request using
the new identity after the restart. Avoid publishing tokens in shell history
or in HTTP tracing and logs.

Use ordinary graceful replacement. If the previous writer could not drain,
consult upstream's retained admission procedure before forcing ownership
transfer. A terminated Pod, a healthy Kubernetes node, or a lost HTTP response
does not settle an in-flight storage write.

## Backup and restore

Stop new writes and wait for accepted work to settle. Back up the complete
cluster root with a consistent storage snapshot or an equivalent
provider-supported mechanism. Include cluster metadata, graph files, policies,
and retained history. Protect the token Secret separately and preserve the
original absolute path for local storage.

Validate the restored cluster with the matching CLI against an isolated claim
or an isolated storage endpoint that preserves its original root URI. Named
branches can reference inherited data and pending deployments are bound to the
original root. This chart's raw restore procedure requires the original URI and
absolute path. For a different root, reconstruct graphs from logical exports.
An exported branch imports as the main branch of a separate graph with fresh
history. Plan the restored graph layout explicitly because the original branch
relationships are lost. Confirm the applied graphs, authorization, and
representative committed reads before serving restored data. For upgrades,
read the published storage compatibility notes first and rehearse recovery from
backup before applying a version that writes newer metadata.

## Further reading

- [Upstream ownership and backup guidance](https://github.com/ModernRelay/omnigraph/blob/v0.18.0/docs/user/deployment.md)
- [Upstream storage failure recovery](https://github.com/ModernRelay/omnigraph/blob/v0.18.0/docs/user/operations/storage-failures.md)
- [Upstream upgrade guidance](https://github.com/ModernRelay/omnigraph/blob/v0.18.0/docs/user/operations/upgrade.md)
