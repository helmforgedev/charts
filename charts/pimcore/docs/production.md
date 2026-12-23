# Production operations

Use an immutable project image, disable bootstrap and project persistence, and
store public assets on RWX or project-configured object storage. Environments
belonging to the same registered instance must reuse the product key, instance
identifier, and encryption secret. Application, administrator, and Mercure
credentials may remain environment-specific.

Enable workers and maintenance only after schema installation. Scale web and
workers independently. Configure resource requests from observed PHP-FPM and
queue behavior, not generic presets.

Back up MariaDB and assets in one recovery window. Retain image digests,
configuration, encryption/registration values, and the Composer lock file.
Test restores and application migrations before every version upgrade.

Monitor pod availability, HTTP runtime probes, PHP-FPM errors, Messenger
failure transports, maintenance completion, MariaDB health, RabbitMQ queue
depth, and asset-volume capacity.

Before upgrading, read Pimcore upgrade notes, build and test a new immutable
image, run database backups, execute migrations once, then roll web and worker
deployments. Never allow every replica to race the same migration.

## RabbitMQ dependency upgrade

The RabbitMQ chart upgrade from 1.8.0 to 1.9.0 also updates the broker from
4.3.6 to 4.4.1. Follow the [RabbitMQ upgrade guide](https://www.rabbitmq.com/docs/upgrade)
and enable all stable feature flags on the healthy existing broker before upgrading.

RabbitMQ 1.9.0 includes common or persistence annotations in its StatefulSet
claim templates. Existing releases that set non-empty
`rabbitmq.commonAnnotations`, `rabbitmq.singleNode.persistence.annotations`, or
`rabbitmq.cluster.persistence.annotations` can encounter an immutable
`spec.volumeClaimTemplates` error. Check the rendered claim template
against the live StatefulSet before upgrading. If the claim metadata changes,
back up the queue data, verify that persistent-volume claims are retained, and
plan a maintenance window. Quiesce Pimcore workers and publishers, then check
that the live RabbitMQ StatefulSet retains PVCs on deletion and scale-down.
Delete only that StatefulSet with `kubectl delete statefulset <name>
--cascade=orphan -n <namespace>` to preserve its pods and claims. Run the Helm
upgrade with the same release name and values. Verify the replacement
StatefulSet adopts the retained claims, RabbitMQ becomes ready, and queues
remain intact before resuming workers. Deployments without claim-template
annotation changes can upgrade normally.
