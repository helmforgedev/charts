<!-- SPDX-License-Identifier: Apache-2.0 -->
# Security

## Workload Identity

The Countly and static-credential backup pods use the chart ServiceAccount with
`automountServiceAccountToken: false`. Workload identity backups use a dedicated
ServiceAccount with token automount disabled by default. IRSA annotations and
EKS Pod Identity associations must identify that ServiceAccount explicitly.
Allow DNS, HTTPS to the S3 and STS endpoints, and the identity provider metadata
endpoint as required by your platform. Confirm these destinations for the
cluster's IPv4 or IPv6 networking. Enable API token mounting only for deliberate
extensions.

## Upstream Root Exception

The pinned official combined image starts `/sbin/my_init` as root and then uses
`setuser countly` for the Node.js processes. Forcing `runAsNonRoot` breaks that
supported entrypoint. The chart drops the default capability set and explicitly
restores the capabilities required to manage file ownership, process identities,
process termination and low-port listeners. It also disables privilege escalation
and applies `RuntimeDefault` seccomp. Init and backup containers use a stricter
non-root, read-only policy.

Re-evaluate the exception whenever the image changes. Do not treat it as a
general exemption for other workloads.

## Credentials

- Prefer `externalMongodb.existingSecret` over an inline URI.
- Prefer `backup.s3.existingSecret` over inline object-store keys.
- Use External Secrets when the cluster already has a managed secret provider.
- Restrict Secret RBAC and rotate MongoDB and object-store credentials.
- Remember that direct values are stored in Helm release Secrets.

## Network Boundaries

The default NetworkPolicy admits both Countly ports from cluster sources and
permits all egress for plugin compatibility. Production policy should narrow:

- dashboard ingress to trusted proxies or operator namespaces;
- API ingress to approved gateways or in-cluster applications;
- egress to cluster DNS, MongoDB, mail, push, webhooks, and other enabled plugin
  destinations;
- backup egress to MongoDB, DNS, and the object-store endpoint.

Test every enabled plugin after tightening policy.

## Public Exposure

Terminate TLS at the Ingress, Gateway, or external load balancer. Keep the
dashboard private where possible. Apply rate limiting and request-size limits at
the edge, and expose the ingestion API only to the client populations that need
it.
