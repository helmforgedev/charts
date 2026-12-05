{{/* SPDX-License-Identifier: Apache-2.0 */}}
{{- define "pomerium.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "pomerium.fullname" -}}
{{- $name := include "pomerium.name" . -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "pomerium.selectorLabels" -}}
app.kubernetes.io/name: {{ include "pomerium.name" . | quote }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
{{- end -}}

{{- define "pomerium.labels" -}}
{{- $labels := include "pomerium.selectorLabels" . | fromYaml -}}
{{- $_ := set $labels "helm.sh/chart" (printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-") -}}
{{- $_ := set $labels "app.kubernetes.io/version" .Chart.AppVersion -}}
{{- $_ := set $labels "app.kubernetes.io/managed-by" .Release.Service -}}
{{- toYaml (mergeOverwrite (deepCopy .Values.commonLabels) $labels) -}}
{{- end -}}

{{- define "pomerium.annotations" -}}
{{- with mergeOverwrite (deepCopy .root.Values.commonAnnotations) (.specific | default dict) -}}
annotations:
  {{- toYaml . | nindent 2 }}
{{- end -}}
{{- end -}}

{{- define "pomerium.image" -}}
{{- printf "%s:%s" .Values.image.repository .Values.image.tag -}}
{{- end -}}

{{- define "pomerium.clusterRoleName" -}}
{{- $name := include "pomerium.fullname" . -}}
{{- printf "%s-ctrl-%s" ($name | trunc 45 | trimSuffix "-") (printf "%s/%s" .Release.Namespace $name | sha256sum | trunc 8) -}}
{{- end -}}

{{- define "pomerium.suffixedName" -}}
{{- $name := printf "%s-%s" (include "pomerium.fullname" .root) .suffix -}}
{{- if gt (len $name) 63 -}}
{{- printf "%s-%s" ($name | trunc 54 | trimSuffix "-") ($name | sha256sum | trunc 8) -}}
{{- else -}}
{{- $name -}}
{{- end -}}
{{- end -}}

{{- define "pomerium.config" -}}
{{- $options := deepCopy .Values.config.options -}}
{{- $_ := set $options "address" (printf ":%v" .Values.containerPorts.http) -}}
{{- $_ := set $options "health_check_addr" (printf ":%v" .Values.containerPorts.health) -}}
{{- $_ := set $options "insecure_server" .Values.config.insecureServer -}}
{{- if .Values.config.routes -}}
{{- $_ := set $options "routes" .Values.config.routes -}}
{{- end -}}
{{- $flags := get $options "runtime_flags" | default dict -}}
{{- $_ := set $options "runtime_flags" (merge (deepCopy $flags) (dict "product_analytics" false)) -}}
{{- if .Values.auth.existingSecret -}}
{{- $_ := set $options "shared_secret_file" "/pomerium/credentials/shared-secret" -}}
{{- $_ := set $options "cookie_secret_file" "/pomerium/credentials/cookie-secret" -}}
{{- end -}}
{{- if .Values.tls.existingSecret -}}
{{- $_ := set $options "certificate_file" "/pomerium/tls/tls.crt" -}}
{{- $_ := set $options "certificate_key_file" "/pomerium/tls/tls.key" -}}
{{- end -}}
{{- $_ := set $options "databroker_storage_type" .Values.storage.type -}}
{{- if eq .Values.storage.type "file" -}}
{{- $_ := set $options "databroker_storage_connection_string" "file:///var/pomerium/databroker" -}}
{{- else if eq .Values.storage.type "postgres" -}}
{{- $_ := set $options "databroker_storage_connection_string_file" (printf "/pomerium/database/%s" .Values.storage.secretKey) -}}
{{- end -}}
{{- toYaml $options -}}
{{- end -}}

{{- define "pomerium.validate" -}}
{{- if eq (int .Values.containerPorts.http) (int .Values.containerPorts.health) -}}
{{- fail "containerPorts.http and containerPorts.health must be different" -}}
{{- end -}}
{{- if eq .Values.mode "controller" -}}
{{- if or .Values.ingress.enabled .Values.gatewayAPI.enabled .Values.service.grpc.enabled .Values.service.ssh.enabled .Values.config.existingSecret .Values.config.options .Values.config.routes .Values.config.insecureServer .Values.auth.existingSecret .Values.tls.existingSecret (ne .Values.storage.type "memory") -}}
{{- fail "controller mode uses an external global Pomerium resource for routes, credentials, TLS and storage; standalone Core values cannot be combined with controller mode" -}}
{{- end -}}
{{- if or .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- fail "controller mode uses one chart-managed replica; use upstream clustered Data Broker topology for native controller HA" -}}
{{- end -}}
{{- $ports := list 5443 (int .Values.containerPorts.http) (int .Values.containerPorts.health) (int .Values.controller.redirect.containerPort) -}}
{{- if .Values.metrics.enabled -}}
{{- $ports = append $ports (int .Values.containerPorts.metrics) -}}
{{- end -}}
{{- if .Values.controller.ssh.enabled -}}
{{- $ports = append $ports (int .Values.controller.ssh.containerPort) -}}
{{- end -}}
{{- if ne (len (uniq $ports)) (len $ports) -}}
{{- fail "controller process ports must be distinct and cannot use its internal gRPC port 5443" -}}
{{- end -}}
{{- else if .Values.service.grpc.enabled -}}
{{- if ne .Values.service.type "ClusterIP" -}}
{{- fail "standalone gRPC requires a private ClusterIP Service" -}}
{{- end -}}
{{- if and (not .Values.config.existingSecret) (eq (get .Values.config.options "services" | default "all") "all") -}}
{{- fail "service.grpc.enabled requires explicitly split Core services or an existing config Secret" -}}
{{- end -}}
{{- if has (int .Values.containerPorts.grpc) (list (int .Values.containerPorts.http) (int .Values.containerPorts.health) (int .Values.containerPorts.metrics)) -}}
{{- fail "containerPorts.grpc must differ from client, probe, and metrics ports" -}}
{{- end -}}
{{- end -}}
{{- if and (eq .Values.mode "core") .Values.service.ssh.enabled (has (int .Values.service.ssh.containerPort) (list (int .Values.containerPorts.http) (int .Values.containerPorts.health) (int .Values.containerPorts.metrics) (int .Values.containerPorts.grpc))) -}}
{{- fail "service.ssh.containerPort must differ from client, probe, metrics, and gRPC ports" -}}
{{- end -}}
{{- if and (eq .Values.mode "core") (not .Values.config.existingSecret) (not .Values.service.grpc.enabled) -}}
{{- $coreServices := get .Values.config.options "services" | default "all" -}}
{{- $grpcAddress := get .Values.config.options "grpc_address" | default ":443" -}}
{{- $grpcPort := trimPrefix ":" (regexFind ":[0-9]+$" $grpcAddress) | int -}}
{{- if and (eq $grpcAddress ":443") (or (has "all" (splitList "," $coreServices)) (has "authenticate" (splitList "," $coreServices)) (has "proxy" (splitList "," $coreServices))) -}}
{{- $grpcPort = ternary 5444 5443 (eq (int .Values.containerPorts.http) 5443) -}}
{{- end -}}
{{- $listeners := list (int .Values.containerPorts.http) (int .Values.containerPorts.health) -}}
{{- if .Values.metrics.enabled -}}
{{- $listeners = append $listeners (int .Values.containerPorts.metrics) -}}
{{- end -}}
{{- if .Values.service.ssh.enabled -}}
{{- $listeners = append $listeners (int .Values.service.ssh.containerPort) -}}
{{- end -}}
{{- if has $grpcPort $listeners -}}
{{- fail (printf "Core client, probe, metrics, and SSH listeners cannot use the internal gRPC port %d" $grpcPort) -}}
{{- end -}}
{{- end -}}
{{- $tcpPorts := list (int .Values.service.port) -}}
{{- if eq .Values.mode "controller" -}}
{{- if .Values.controller.redirect.enabled -}}
{{- $tcpPorts = append $tcpPorts (int .Values.controller.redirect.servicePort) -}}
{{- end -}}
{{- if .Values.controller.ssh.enabled -}}
{{- $tcpPorts = append $tcpPorts (int .Values.controller.ssh.servicePort) -}}
{{- end -}}
{{- else -}}
{{- if .Values.service.grpc.enabled -}}
{{- $tcpPorts = append $tcpPorts (int .Values.service.grpc.port) -}}
{{- end -}}
{{- if .Values.service.ssh.enabled -}}
{{- $tcpPorts = append $tcpPorts (int .Values.service.ssh.port) -}}
{{- end -}}
{{- end -}}
{{- if ne (len (uniq $tcpPorts)) (len $tcpPorts) -}}
{{- fail "client, redirect, gRPC, and SSH TCP Service ports must be distinct" -}}
{{- end -}}
{{- if and .Values.config.insecureServer .Values.tls.existingSecret -}}
{{- fail "tls.existingSecret requires config.insecureServer=false" -}}
{{- end -}}
{{- if and (eq .Values.storage.type "postgres") (not .Values.storage.existingSecret) (not .Values.config.existingSecret) -}}
{{- fail "storage.existingSecret is required for the postgres storage backend" -}}
{{- end -}}
{{- if or (gt (int .Values.replicaCount) 1) .Values.autoscaling.enabled -}}
{{- if or (ne .Values.storage.type "postgres") (not (or .Values.auth.existingSecret .Values.config.existingSecret)) -}}
{{- fail "multiple Core replicas require postgres storage and externally managed authentication secrets" -}}
{{- end -}}
{{- end -}}
{{- if and .Values.autoscaling.enabled (gt (int .Values.autoscaling.minReplicas) (int .Values.autoscaling.maxReplicas)) -}}
{{- fail "autoscaling.maxReplicas must be greater than or equal to autoscaling.minReplicas" -}}
{{- end -}}
{{- if and .Values.metrics.serviceMonitor.enabled (not .Values.metrics.enabled) -}}
{{- fail "metrics.serviceMonitor.enabled requires metrics.enabled" -}}
{{- end -}}
{{- if and .Values.metrics.enabled (has (int .Values.containerPorts.metrics) (list (int .Values.containerPorts.http) (int .Values.containerPorts.health))) -}}
{{- fail "containerPorts.metrics must differ from the client and probe ports" -}}
{{- end -}}
{{- if and (or .Values.ingress.enabled .Values.gatewayAPI.enabled) (not .Values.config.insecureServer) -}}
{{- fail "standalone Ingress and HTTPRoute require config.insecureServer=true with TLS at the edge" -}}
{{- end -}}
{{- if and .Values.ingress.enabled (or (not .Values.ingress.hosts) (not .Values.ingress.tls)) -}}
{{- fail "enabled ingress requires ingress.hosts and ingress.tls" -}}
{{- end -}}
{{- if and .Values.gatewayAPI.enabled (not .Values.gatewayAPI.httpRoutes) -}}
{{- fail "gatewayAPI.httpRoutes must contain at least one route" -}}
{{- end -}}
{{- end -}}
