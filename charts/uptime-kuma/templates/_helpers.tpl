{{/* SPDX-License-Identifier: Apache-2.0 */}}
{{- define "uptime-kuma.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "uptime-kuma.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name (include "uptime-kuma.name" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "uptime-kuma.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "uptime-kuma.labels" -}}
helm.sh/chart: {{ include "uptime-kuma.chart" . }}
{{ include "uptime-kuma.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: helmforge
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "uptime-kuma.selectorLabels" -}}
app.kubernetes.io/name: {{ include "uptime-kuma.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "uptime-kuma.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "uptime-kuma.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "uptime-kuma.backupServiceAccountName" -}}
{{- if .Values.backup.serviceAccount.create -}}
{{- default (printf "%s-backup" (include "uptime-kuma.fullname" .)) .Values.backup.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.backup.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "uptime-kuma.renderAnnotations" -}}
{{- $root := .root | default . -}}
{{- $specific := .specific -}}
{{- $common := $root.Values.commonAnnotations | default dict -}}
{{- $merged := merge (dict) ($specific | default dict) $common -}}
{{- if $merged }}
annotations:
{{- toYaml $merged | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "uptime-kuma.image" -}}
{{- printf "%s:%s" .Values.image.repository .Values.image.tag -}}
{{- end -}}

{{- define "uptime-kuma.httpRouteName" -}}
{{- $root := index . "root" -}}
{{- $route := index . "route" -}}
{{- $fullname := include "uptime-kuma.fullname" $root -}}
{{- $routeName := $route.name | default "" | trunc 32 | trimSuffix "-" -}}
{{- if $routeName -}}
{{- printf "%s-%s" ($fullname | trunc (int (sub 62 (len $routeName))) | trimSuffix "-") $routeName | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $fullname -}}
{{- end -}}
{{- end -}}

{{- define "uptime-kuma.externalSecretName" -}}
{{- $root := index . "root" -}}
{{- $item := index . "item" -}}
{{- $fullname := include "uptime-kuma.fullname" $root -}}
{{- $itemName := $item.name | default "external" | trunc 32 | trimSuffix "-" -}}
{{- printf "%s-%s" ($fullname | trunc (int (sub 62 (len $itemName))) | trimSuffix "-") $itemName | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* Database type */}}
{{- define "uptime-kuma.dbType" -}}
{{- .Values.database.type | default "sqlite" -}}
{{- end -}}

{{/* Database host */}}
{{- define "uptime-kuma.dbHost" -}}
{{- if .Values.mysql.enabled -}}
{{- printf "%s-mysql" .Release.Name -}}
{{- else -}}
{{- .Values.database.external.host -}}
{{- end -}}
{{- end -}}

{{/* Database port */}}
{{- define "uptime-kuma.dbPort" -}}
{{- if .Values.mysql.enabled -}}
{{- .Values.mysql.service.port | default 3306 -}}
{{- else -}}
{{- .Values.database.external.port | default "3306" -}}
{{- end -}}
{{- end -}}

{{/* Database name */}}
{{- define "uptime-kuma.dbName" -}}
{{- if .Values.mysql.enabled -}}
{{- .Values.mysql.auth.database | default "uptime_kuma" -}}
{{- else -}}
{{- .Values.database.external.name | default "uptime_kuma" -}}
{{- end -}}
{{- end -}}

{{/* Database username */}}
{{- define "uptime-kuma.dbUsername" -}}
{{- if .Values.mysql.enabled -}}
{{- .Values.mysql.auth.username | default "uptime_kuma" -}}
{{- else -}}
{{- .Values.database.external.username | default "uptime_kuma" -}}
{{- end -}}
{{- end -}}

{{/* Database secret name */}}
{{- define "uptime-kuma.dbSecretName" -}}
{{- if .Values.mysql.enabled -}}
{{- printf "%s-mysql-auth" .Release.Name -}}
{{- else if .Values.database.external.existingSecret -}}
{{- .Values.database.external.existingSecret -}}
{{- else -}}
{{- printf "%s-db" (include "uptime-kuma.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/* Database secret password key */}}
{{- define "uptime-kuma.dbSecretPasswordKey" -}}
{{- if .Values.mysql.enabled -}}
{{- "mysql-user-password" -}}
{{- else if .Values.database.external.existingSecret -}}
{{- .Values.database.external.existingSecretPasswordKey | default "password" -}}
{{- else -}}
{{- "password" -}}
{{- end -}}
{{- end -}}

{{/* Data PVC claim name */}}
{{- define "uptime-kuma.dataClaimName" -}}
{{- if .Values.persistence.existingClaim -}}
{{- .Values.persistence.existingClaim -}}
{{- else -}}
{{- printf "%s-data" (include "uptime-kuma.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/* Backup S3 secret name */}}
{{- define "uptime-kuma.backupSecretName" -}}
{{- if .Values.backup.s3.existingSecret -}}
{{- .Values.backup.s3.existingSecret -}}
{{- else -}}
{{- printf "%s-backup-s3" (include "uptime-kuma.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "uptime-kuma.backupSecretAccessKeyKey" -}}
{{- .Values.backup.s3.existingSecretAccessKeyKey | default "access-key" -}}
{{- end -}}

{{- define "uptime-kuma.backupSecretSecretKeyKey" -}}
{{- .Values.backup.s3.existingSecretSecretKeyKey | default "secret-key" -}}
{{- end -}}

{{/* Validate values that must fail before rendering workloads. */}}
{{- define "uptime-kuma.validate" -}}
{{- if has .Values.image.tag (list "latest" "stable" "main" "master" "edge") -}}
{{- fail "image.tag must be an immutable release tag" -}}
{{- end -}}
{{- if and .Values.mysql.enabled (ne .Values.database.type "mariadb") -}}
{{- fail "mysql.enabled=true requires database.type=mariadb" -}}
{{- end -}}
{{- if and (eq .Values.database.type "mariadb") (not .Values.mysql.enabled) (empty .Values.database.external.host) -}}
{{- fail "database.external.host is required when database.type=mariadb and mysql.enabled=false" -}}
{{- end -}}
{{- if and (eq .Values.database.type "mariadb") (not .Values.mysql.enabled) (empty .Values.database.external.password) (empty .Values.database.external.existingSecret) -}}
{{- fail "database.external.password or database.external.existingSecret is required when database.type=mariadb and mysql.enabled=false" -}}
{{- end -}}
{{- if and .Values.podDisruptionBudget.enabled (ne .Values.podDisruptionBudget.minAvailable nil) (ne .Values.podDisruptionBudget.maxUnavailable nil) -}}
{{- fail "set only one of podDisruptionBudget.minAvailable or podDisruptionBudget.maxUnavailable" -}}
{{- end -}}
{{- if and .Values.backup.enabled (eq .Values.database.type "sqlite") (not .Values.persistence.enabled) -}}
{{- fail "backup.enabled=true in SQLite mode requires persistence.enabled=true" -}}
{{- end -}}
{{- if and .Values.backup.enabled (empty .Values.backup.s3.endpoint) -}}
{{- fail "backup.s3.endpoint is required when backup.enabled=true" -}}
{{- end -}}
{{- if and .Values.backup.enabled (empty .Values.backup.s3.bucket) -}}
{{- fail "backup.s3.bucket is required when backup.enabled=true" -}}
{{- end -}}
{{- if and .Values.backup.enabled (not .Values.backup.s3.credentialsFromPodIdentity) (empty .Values.backup.s3.existingSecret) (or (empty .Values.backup.s3.accessKey) (empty .Values.backup.s3.secretKey)) -}}
{{- fail "backup.s3.accessKey and backup.s3.secretKey are both required when backup.s3.existingSecret is empty" -}}
{{- end -}}
{{- if and .Values.ingress.enabled (empty .Values.ingress.hosts) -}}
{{- fail "ingress.hosts must contain at least one host when ingress.enabled=true" -}}
{{- end -}}
{{- if and .Values.gatewayAPI.enabled (empty .Values.gatewayAPI.httpRoutes) -}}
{{- fail "gatewayAPI.httpRoutes must contain at least one route when gatewayAPI.enabled=true" -}}
{{- end -}}
{{- if and .Values.externalSecrets.enabled (empty .Values.externalSecrets.items) -}}
{{- fail "externalSecrets.items must contain at least one item when externalSecrets.enabled=true" -}}
{{- end -}}
{{- if or (hasKey .Values.podLabels "app.kubernetes.io/name") (hasKey .Values.podLabels "app.kubernetes.io/instance") -}}
{{- fail "podLabels must not override app.kubernetes.io/name or app.kubernetes.io/instance" -}}
{{- end -}}
{{- end -}}
