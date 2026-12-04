#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Run on a broker. The node certificate authenticates to the INTERNAL listener.
set -eu
umask 077
if [ "$#" -lt 2 ]; then
  echo "usage: access.sh password|delete-user|grant-write|revoke-write|grant-read|revoke-read USER [TOPIC [GROUP]]" >&2
  exit 2
fi
action=$1
user=$2
shift 2
for name in "$user" "$@"; do
  case "$name" in ''|*[!a-zA-Z0-9._-]*) echo "Expected a literal Kafka name" >&2; exit 2;; esac
done
command_config=/opt/helmforge/kafka/node-client.properties
bootstrap=$(sed -n 's/^advertised.listeners=.*INTERNAL:\/\/\([^,]*\).*/\1/p' "${KAFKA_CONFIG_FILE:-/tmp/server.properties}")
[ -n "$bootstrap" ] || { echo "Run on a broker with security.mode=scram" >&2; exit 1; }
export KAFKA_OPTS=
configs() {
  /opt/kafka/bin/kafka-configs.sh --bootstrap-server "$bootstrap" --command-config "$command_config" --entity-type users --entity-name "$user" --alter "$@"
}
acl() {
  /opt/kafka/bin/kafka-acls.sh --bootstrap-server "$bootstrap" --command-config "$command_config" "$@" --allow-principal "User:$user"
}
case "$action" in
  password)
    [ "$#" -eq 0 ] || exit 2
    password=
    IFS= read -r password || [ -n "$password" ]
    case "$password" in ''|*[!A-Za-z0-9_-]*) echo "Use a random base64url password without padding" >&2; exit 2;; esac
    [ "${#password}" -ge 24 ] || { echo "Use at least 24 characters" >&2; exit 2; }
    config=$(mktemp /tmp/kafka-scram.XXXXXX)
    trap 'rm -f "$config"' EXIT
    printf 'SCRAM-SHA-512=iterations=8192,password=%s\n' "$password" > "$config"
    configs --add-config-file "$config" >/dev/null 2>&1 || { echo "Kafka rejected the credential update; check node TLS and broker availability" >&2; exit 1; }
    ;;
  delete-user) [ "$#" -eq 0 ] && configs --delete-config SCRAM-SHA-512 ;;
  grant-write|revoke-write|grant-read|revoke-read)
    case "$action" in
      *write) [ "$#" -eq 1 ] || exit 2 ;;
      *read) [ "$#" -eq 2 ] || exit 2 ;;
    esac
    case "$action" in grant-*) change=--add;; revoke-*) change=--remove;; esac
    case "$action" in
      *write) acl "$change" --force --topic "$1" --operation Write --operation Describe ;;
      *read)
        acl "$change" --force --topic "$1" --operation Read --operation Describe
        acl "$change" --force --group "$2" --operation Read
        ;;
    esac
    ;;
  *) echo "Unknown operation: $action" >&2; exit 2 ;;
esac
