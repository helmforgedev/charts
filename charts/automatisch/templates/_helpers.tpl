{{/* SPDX-License-Identifier: Apache-2.0 */}}
{{- define "automatisch.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "automatisch.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name (include "automatisch.name" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "automatisch.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "automatisch.labels" -}}
helm.sh/chart: {{ include "automatisch.chart" . }}
{{ include "automatisch.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: helmforge
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "automatisch.selectorLabels" -}}
app.kubernetes.io/name: {{ include "automatisch.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "automatisch.webSelectorLabels" -}}
{{ include "automatisch.selectorLabels" . }}
app.kubernetes.io/component: web
{{- end -}}

{{- define "automatisch.workerSelectorLabels" -}}
{{ include "automatisch.selectorLabels" . }}
app.kubernetes.io/component: worker
{{- end -}}

{{- define "automatisch.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "automatisch.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "automatisch.validate" -}}
{{- if and (not .Values.postgresql.enabled) (not .Values.database.external.host) -}}
{{- fail "database.external.host is required when postgresql.enabled is false" -}}
{{- end -}}
{{- if and (not .Values.postgresql.enabled) (not .Values.database.external.existingSecret) (not .Values.database.external.password) -}}
{{- fail "database.external.password or database.external.existingSecret is required when postgresql.enabled is false" -}}
{{- end -}}
{{- if and (not .Values.redis.enabled) (not .Values.redis_config.external.host) -}}
{{- fail "redis_config.external.host is required when redis.enabled is false" -}}
{{- end -}}
{{- if and .Values.redis.enabled (dig "tls" "enabled" false .Values.redis) -}}
{{- fail "redis.tls.enabled is not supported by the Automatisch Redis client contract" -}}
{{- end -}}
{{- if and .Values.ingress.enabled (not .Values.ingress.hosts) -}}
{{- fail "ingress.enabled requires ingress.hosts to contain at least one host" -}}
{{- end -}}
{{- if .Values.ingress.enabled -}}
{{- range $index, $host := .Values.ingress.hosts -}}
{{- if not $host.host -}}
{{- fail (printf "ingress.hosts[%d].host is required when ingress.enabled is true" $index) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $selectorLabels := include "automatisch.selectorLabels" . | fromYaml -}}
{{- range $key, $_ := .Values.podLabels -}}
{{- if or (hasKey $selectorLabels $key) (eq $key "app.kubernetes.io/component") -}}
{{- fail (printf "podLabels must not override selector label %q" $key) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "automatisch.image" -}}
{{- printf "%s:%s" .Values.image.repository .Values.image.tag -}}
{{- end -}}

{{/* ======================================================================= */}}
{{/* Database helpers                                                         */}}
{{/* ======================================================================= */}}

{{/* Database host */}}
{{- define "automatisch.dbHost" -}}
{{- if .Values.postgresql.enabled -}}
{{- printf "%s-postgresql" .Release.Name -}}
{{- else -}}
{{- .Values.database.external.host -}}
{{- end -}}
{{- end -}}

{{/* Database port */}}
{{- define "automatisch.dbPort" -}}
{{- if .Values.postgresql.enabled -}}
{{- "5432" -}}
{{- else -}}
{{- .Values.database.external.port | default "5432" -}}
{{- end -}}
{{- end -}}

{{/* Database name */}}
{{- define "automatisch.dbName" -}}
{{- if .Values.postgresql.enabled -}}
{{- .Values.postgresql.auth.database | default "automatisch" -}}
{{- else -}}
{{- .Values.database.external.name | default "automatisch" -}}
{{- end -}}
{{- end -}}

{{/* Database username */}}
{{- define "automatisch.dbUsername" -}}
{{- if .Values.postgresql.enabled -}}
{{- .Values.postgresql.auth.username | default "automatisch" -}}
{{- else -}}
{{- .Values.database.external.username | default "automatisch" -}}
{{- end -}}
{{- end -}}

{{/* Database secret name for password */}}
{{- define "automatisch.dbSecretName" -}}
{{- if .Values.postgresql.enabled -}}
{{- printf "%s-postgresql-auth" .Release.Name -}}
{{- else if .Values.database.external.existingSecret -}}
{{- .Values.database.external.existingSecret -}}
{{- else -}}
{{- printf "%s-db" (include "automatisch.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/* Database secret password key */}}
{{- define "automatisch.dbSecretPasswordKey" -}}
{{- if .Values.postgresql.enabled -}}
{{- "user-password" -}}
{{- else if .Values.database.external.existingSecret -}}
{{- .Values.database.external.existingSecretPasswordKey | default "password" -}}
{{- else -}}
{{- "password" -}}
{{- end -}}
{{- end -}}

{{/* ======================================================================= */}}
{{/* Redis helpers                                                            */}}
{{/* ======================================================================= */}}

{{/* Redis subchart fullname, mirrored from Redis 3.1. */}}
{{- define "automatisch.redisFullname" -}}
{{- if .Values.redis.fullnameOverride -}}
{{- .Values.redis.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default "redis" .Values.redis.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* Redis host */}}
{{- define "automatisch.redisHost" -}}
{{- if .Values.redis.enabled -}}
{{- if eq .Values.redis.architecture "replication" -}}
{{- printf "%s-primary" (include "automatisch.redisFullname" .) -}}
{{- else -}}
{{- printf "%s-client" (include "automatisch.redisFullname" .) -}}
{{- end -}}
{{- else -}}
{{- .Values.redis_config.external.host -}}
{{- end -}}
{{- end -}}

{{/* Redis secret name */}}
{{- define "automatisch.redisSecretName" -}}
{{- if .Values.redis.enabled -}}
{{- if .Values.redis.auth.existingSecret -}}
{{- .Values.redis.auth.existingSecret -}}
{{- else -}}
{{- printf "%s-auth" (include "automatisch.redisFullname" .) -}}
{{- end -}}
{{- else if .Values.redis_config.external.existingSecret -}}
{{- .Values.redis_config.external.existingSecret -}}
{{- else -}}
{{- printf "%s-redis" (include "automatisch.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/* Redis secret password key */}}
{{- define "automatisch.redisSecretPasswordKey" -}}
{{- if .Values.redis.enabled -}}
{{- .Values.redis.auth.existingSecretPasswordKey | default "redis-password" -}}
{{- else if .Values.redis_config.external.existingSecret -}}
{{- .Values.redis_config.external.existingSecretPasswordKey | default "password" -}}
{{- else -}}
{{- "password" -}}
{{- end -}}
{{- end -}}

{{/* Redis port */}}
{{- define "automatisch.redisPort" -}}
{{- if .Values.redis.enabled -}}
{{- "6379" -}}
{{- else -}}
{{- .Values.redis_config.external.port | default "6379" -}}
{{- end -}}
{{- end -}}

{{/* ======================================================================= */}}
{{/* App secret helpers                                                       */}}
{{/* ======================================================================= */}}

{{/* App secret name */}}
{{- define "automatisch.appSecretName" -}}
{{- printf "%s-app" (include "automatisch.fullname" .) -}}
{{- end -}}

{{- define "automatisch.renderAnnotations" -}}
{{- $common := deepCopy (.root.Values.commonAnnotations | default dict) -}}
{{- $specific := .specific | default dict -}}
{{- $annotations := mergeOverwrite $common $specific -}}
{{- with $annotations }}
annotations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}
