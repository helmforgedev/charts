{{/* SPDX-License-Identifier: Apache-2.0 */}}
{{/*
Chart name, truncated to 63 characters.
*/}}
{{- define "minecraft.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Fully qualified app name, truncated to 63 characters.
*/}}
{{- define "minecraft.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Chart label value.
*/}}
{{- define "minecraft.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels applied to all resources.
*/}}
{{- define "minecraft.labels" -}}
helm.sh/chart: {{ include "minecraft.chart" . }}
{{ include "minecraft.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: minecraft
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
Selector labels used for pod matching.
*/}}
{{- define "minecraft.selectorLabels" -}}
app.kubernetes.io/name: {{ include "minecraft.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
ServiceAccount name.
*/}}
{{- define "minecraft.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "minecraft.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Secret name for RCON password.
*/}}
{{- define "minecraft.secretName" -}}
{{- if .Values.rcon.existingSecret }}
{{- .Values.rcon.existingSecret }}
{{- else }}
{{- include "minecraft.fullname" . }}
{{- end }}
{{- end }}

{{/*
Secret key for RCON password.
*/}}
{{- define "minecraft.secretKey" -}}
{{- if .Values.rcon.existingSecret }}
{{- .Values.rcon.existingSecretKey }}
{{- else }}
{{- print "rcon-password" }}
{{- end }}
{{- end }}

{{/*
Backup secret name for S3 credentials.
*/}}
{{- define "minecraft.backupSecretName" -}}
{{- if .Values.backup.s3.existingSecret }}
{{- .Values.backup.s3.existingSecret }}
{{- else }}
{{- printf "%s-backup" (include "minecraft.fullname" .) }}
{{- end }}
{{- end }}

{{/*
ConfigMap name for backup scripts.
*/}}
{{- define "minecraft.backupConfigMapName" -}}
{{- printf "%s-backup-scripts" (include "minecraft.fullname" .) }}
{{- end }}

{{/*
Validate backup configuration. Fails if required fields are missing.
*/}}
{{- define "minecraft.backupEnabled" -}}
{{- if .Values.backup.enabled }}
{{- if not .Values.backup.s3.endpoint }}
{{- fail "backup.s3.endpoint is required when backup is enabled" }}
{{- end }}
{{- if not .Values.backup.s3.bucket }}
{{- fail "backup.s3.bucket is required when backup is enabled" }}
{{- end }}
{{- if and (not .Values.backup.s3.credentialsFromPodIdentity) (not .Values.backup.s3.existingSecret) (not .Values.backup.s3.accessKey) }}
{{- fail "backup.s3.accessKey or backup.s3.existingSecret is required when backup is enabled and credentialsFromPodIdentity is false" }}
{{- end }}
{{- if and (not .Values.backup.s3.credentialsFromPodIdentity) (not .Values.backup.s3.existingSecret) (not .Values.backup.s3.secretKey) }}
{{- fail "backup.s3.secretKey or backup.s3.existingSecret is required when backup is enabled and credentialsFromPodIdentity is false" }}
{{- end }}
{{- if and .Values.backup.s3.credentialsFromPodIdentity (not .Values.backup.s3.region) }}
{{- fail "backup.s3.region is required when backup.s3.credentialsFromPodIdentity is true" }}
{{- end }}
{{- if not .Values.persistence.enabled }}
{{- fail "persistence.enabled must be true when backup is enabled" }}
{{- end }}
{{- if not .Values.rcon.enabled }}
{{- fail "rcon.enabled must be true when backup is enabled (required for save coordination)" }}
{{- end }}
true
{{- end }}
{{- end }}

{{/*
Image string with tag fallback to appVersion.
*/}}
{{- define "minecraft.image" -}}
{{- printf "%s:%s" .Values.image.repository .Values.image.tag }}
{{- end }}

{{/*
Merge security defaults in the template so they also apply when Helm
--reuse-values carries forward a previous chart's partial context maps.
Explicit release values always win.
*/}}
{{- define "minecraft.podSecurityContext" -}}
{{- $defaults := dict
  "fsGroup" 1000
  "fsGroupChangePolicy" "Always"
  "seccompProfile" (dict "type" "RuntimeDefault")
-}}
{{- toYaml (mergeOverwrite (deepCopy $defaults) (default (dict) .Values.podSecurityContext)) -}}
{{- end -}}

{{- define "minecraft.securityContext" -}}
{{- $defaults := dict
  "runAsUser" 1000
  "runAsGroup" 1000
  "runAsNonRoot" true
  "allowPrivilegeEscalation" false
  "readOnlyRootFilesystem" true
  "capabilities" (dict "drop" (list "ALL"))
-}}
{{- toYaml (mergeOverwrite (deepCopy $defaults) (default (dict) .Values.securityContext)) -}}
{{- end -}}

{{- define "minecraft.backupArchiveSecurityContext" -}}
{{- $server := include "minecraft.securityContext" . | fromYaml -}}
{{- $identity := pick $server "runAsUser" "runAsGroup" "runAsNonRoot" -}}
{{- $backupPodIdentity := pick (default (dict) .Values.backup.podSecurityContext) "runAsUser" "runAsGroup" "runAsNonRoot" -}}
{{- toYaml (mergeOverwrite $identity $backupPodIdentity (default (dict) .Values.backup.securityContext)) -}}
{{- end -}}

{{- define "minecraft.backupPodSecurityContext" -}}
{{- $server := include "minecraft.podSecurityContext" . | fromYaml -}}
{{- $backup := deepCopy (default (dict) .Values.backup.podSecurityContext) -}}
{{- if and (ne $server.fsGroup nil) (not (hasKey $backup "fsGroup")) (not (hasKey $backup "supplementalGroups")) -}}
{{- $_ := set $backup "supplementalGroups" (list $server.fsGroup) -}}
{{- end -}}
{{- toYaml $backup -}}
{{- end -}}

{{- define "minecraft.metricsSecurityContext" -}}
{{- $defaults := dict
  "runAsUser" 1000
  "runAsGroup" 1000
  "runAsNonRoot" true
  "allowPrivilegeEscalation" false
  "readOnlyRootFilesystem" true
  "capabilities" (dict "drop" (list "ALL"))
-}}
{{- toYaml (mergeOverwrite (deepCopy $defaults) (default (dict) .Values.metrics.securityContext)) -}}
{{- end -}}

{{/*
Validate required runtime settings before rendering workloads.
*/}}
{{- define "minecraft.validate" -}}
{{- if not .Values.server.eula -}}
{{- fail "server.eula must be true to accept the Minecraft EULA" -}}
{{- end -}}
{{- end -}}

{{/*
Render merged annotations: root.Values.commonAnnotations and specific annotations.
Usage: {{- include "minecraft.renderAnnotations" (dict "root" . "specific" .Values.service.annotations) | nindent 2 }}
*/}}
{{- define "minecraft.renderAnnotations" -}}
{{- $root := .root | default . -}}
{{- $specific := .specific | default dict -}}
{{- $annotations := merge (deepCopy $specific) (deepCopy ($root.Values.commonAnnotations | default dict)) -}}
{{- with $annotations }}
annotations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Backup — dedicated ServiceAccount name */}}
{{- define "minecraft.backupServiceAccountName" -}}
{{- if .Values.backup.serviceAccount.create -}}
{{- default (printf "%s-backup" (include "minecraft.fullname" .)) .Values.backup.serviceAccount.name -}}
{{- else -}}
{{- required "minecraft: backup.serviceAccount.name is required when backup.serviceAccount.create is false" .Values.backup.serviceAccount.name -}}
{{- end -}}
{{- end -}}
