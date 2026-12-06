{{/* SPDX-License-Identifier: Apache-2.0 */}}
{{- define "omnigraph.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "omnigraph.fullname" -}}
{{- $name := include "omnigraph.name" . -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "omnigraph.selectorLabels" -}}
app.kubernetes.io/name: {{ include "omnigraph.name" . | quote }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
{{- end -}}

{{- define "omnigraph.labels" -}}
{{- $labels := include "omnigraph.selectorLabels" . | fromYaml -}}
{{- $_ := set $labels "helm.sh/chart" (printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-") -}}
{{- $_ := set $labels "app.kubernetes.io/version" .Chart.AppVersion -}}
{{- $_ := set $labels "app.kubernetes.io/managed-by" .Release.Service -}}
{{- toYaml (mergeOverwrite (deepCopy .Values.commonLabels) $labels) -}}
{{- end -}}

{{- define "omnigraph.annotations" -}}
{{- with mergeOverwrite (deepCopy .root.Values.commonAnnotations) (.specific | default dict) -}}
annotations:
  {{- toYaml . | nindent 2 }}
{{- end -}}
{{- end -}}

{{- define "omnigraph.suffixedName" -}}
{{- $name := printf "%s-%s" (include "omnigraph.fullname" .root) .suffix -}}
{{- if gt (len $name) 63 -}}
{{- printf "%s-%s" ($name | trunc 54 | trimSuffix "-") ($name | sha256sum | trunc 8) -}}
{{- else -}}
{{- $name -}}
{{- end -}}
{{- end -}}

{{- define "omnigraph.image" -}}
{{- $image := printf "%s:%s" .Values.image.repository .Values.image.tag -}}
{{- with .Values.global.imageRegistry -}}
{{- $image = printf "%s/%s" (trimSuffix "/" .) $image -}}
{{- end -}}
{{- with .Values.image.digest -}}
{{- $image = printf "%s@%s" $image . -}}
{{- end -}}
{{- $image -}}
{{- end -}}

{{- define "omnigraph.authSecret" -}}
{{- default (include "omnigraph.suffixedName" (dict "root" . "suffix" "auth")) .Values.auth.existingSecret -}}
{{- end -}}

{{- define "omnigraph.bootstrapConfigMap" -}}
{{- default (include "omnigraph.suffixedName" (dict "root" . "suffix" "bootstrap")) .Values.bootstrap.existingConfigMap -}}
{{- end -}}

{{- define "omnigraph.pvcName" -}}
{{- default (include "omnigraph.fullname" .) .Values.storage.existingClaim -}}
{{- end -}}

{{- define "omnigraph.clusterRoot" -}}
{{- if eq .Values.storage.type "local" -}}
{{- printf "file://%s/cluster" .Values.storage.mountPath -}}
{{- else -}}
{{- .Values.storage.s3.uri -}}
{{- end -}}
{{- end -}}

{{- define "omnigraph.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "omnigraph.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "omnigraph.containerSecurity" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
runAsNonRoot: true
capabilities:
  drop: ["ALL"]
seccompProfile:
  type: RuntimeDefault
{{- end -}}

{{- define "omnigraph.validate" -}}
{{- if and (eq .Values.listenAddress "0.0.0.0") (or (has "IPv6" .Values.service.ipFamilies) (has .Values.service.ipFamilyPolicy (list "PreferDualStack" "RequireDualStack"))) -}}
{{- fail "An IPv6 or dual-stack Service requires listenAddress=::" -}}
{{- end -}}
{{- if le (int .Values.terminationGracePeriodSeconds) (int .Values.shutdownGraceSeconds) -}}
{{- fail "terminationGracePeriodSeconds must exceed shutdownGraceSeconds" -}}
{{- end -}}
{{- if and (not .Values.bootstrap.enabled) (not .Values.auth.existingSecret) -}}
{{- fail "auth.existingSecret is required when bootstrap is disabled" -}}
{{- end -}}
{{- if eq .Values.storage.type "s3" -}}
{{- if or .Values.bootstrap.enabled .Values.storage.existingClaim -}}
{{- fail "S3 expects a pre-applied root and requires bootstrap.enabled=false and no storage.existingClaim" -}}
{{- end -}}
{{- if or (not .Values.storage.s3.uri) (not .Values.storage.s3.region) -}}
{{- fail "storage.s3.uri and storage.s3.region are required for S3" -}}
{{- end -}}
{{- if and (hasPrefix "http://" .Values.storage.s3.endpoint) (not .Values.storage.s3.allowHttp) -}}
{{- fail "storage.s3.allowHttp is required for an HTTP S3 endpoint" -}}
{{- end -}}
{{- end -}}
{{- if and .Values.ingress.enabled (not .Values.ingress.hosts) -}}
{{- fail "ingress.hosts is required when ingress.enabled=true" -}}
{{- end -}}
{{- if and .Values.gatewayAPI.enabled (not .Values.gatewayAPI.httpRoutes) -}}
{{- fail "gatewayAPI.httpRoutes is required when gatewayAPI.enabled=true" -}}
{{- end -}}
{{- if and .Values.externalSecrets.enabled (not .Values.externalSecrets.items) -}}
{{- fail "externalSecrets.items is required when externalSecrets.enabled=true" -}}
{{- end -}}
{{- $reserved := list "OMNIGRAPH_SERVER_BEARER_TOKENS_JSON" "OMNIGRAPH_SERVER_BEARER_TOKENS_FILE" "OMNIGRAPH_SERVER_BEARER_TOKEN" "OMNIGRAPH_SERVER_BEARER_TOKENS_AWS_SECRET" "AWS_REGION" "AWS_ENDPOINT_URL_S3" "AWS_S3_FORCE_PATH_STYLE" "AWS_ALLOW_HTTP" "AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" "AWS_SESSION_TOKEN" -}}
{{- range .Values.extraEnv -}}
{{- if has .name $reserved -}}
{{- fail (printf "extraEnv cannot override chart-managed %s" .name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
