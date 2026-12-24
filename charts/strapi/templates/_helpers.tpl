{{/* SPDX-License-Identifier: Apache-2.0 */}}
{{- define "strapi.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "strapi.validate" -}}
{{- $_ := include "strapi.databaseMode" . -}}
{{- $_ := include "strapi.replicaCount" . -}}
{{- end -}}

{{- define "strapi.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name (include "strapi.name" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "strapi.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "strapi.labels" -}}
helm.sh/chart: {{ include "strapi.chart" . }}
{{ include "strapi.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: helmforge
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "strapi.selectorLabels" -}}
app.kubernetes.io/name: {{ include "strapi.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "strapi.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "strapi.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "strapi.image" -}}
{{- printf "%s:%s" .Values.image.repository .Values.image.tag -}}
{{- end -}}

{{- define "strapi.databaseMode" -}}
{{- $mode := .Values.database.mode | default "auto" -}}
{{- if not (has $mode (list "auto" "sqlite" "external" "postgresql" "mysql")) -}}
{{- fail (printf "database.mode must be one of: auto, sqlite, external, postgresql, mysql (got %s)" $mode) -}}
{{- end -}}
{{- $hasExternal := or (ne (.Values.database.external.host | default "") "") (ne (.Values.database.external.existingSecret | default "") "") -}}
{{- $hasPostgresql := .Values.postgresql.enabled | default false -}}
{{- $hasMysql := .Values.mysql.enabled | default false -}}
{{- $vendor := .Values.database.external.vendor | default "postgres" -}}
{{- if not (has $vendor (list "postgres" "mysql")) -}}
{{- fail (printf "database.external.vendor must be one of: postgres, mysql (got %s)" $vendor) -}}
{{- end -}}
{{- if eq $mode "auto" -}}
  {{- $count := 0 -}}
  {{- if $hasExternal -}}{{- $count = add1 $count -}}{{- end -}}
  {{- if $hasPostgresql -}}{{- $count = add1 $count -}}{{- end -}}
  {{- if $hasMysql -}}{{- $count = add1 $count -}}{{- end -}}
  {{- if gt $count 1 -}}
    {{- fail "strapi database selection is ambiguous: configure only one of database.external.host, postgresql.enabled, or mysql.enabled" -}}
  {{- end -}}
  {{- if $hasExternal -}}external
  {{- else if $hasPostgresql -}}postgresql
  {{- else if $hasMysql -}}mysql
  {{- else -}}sqlite
  {{- end -}}
{{- else -}}
  {{- if and (eq $mode "sqlite") (or $hasExternal $hasPostgresql $hasMysql) -}}
    {{- fail "database.mode=sqlite cannot be combined with database.external, postgresql.enabled, or mysql.enabled" -}}
  {{- end -}}
  {{- if and (eq $mode "external") (not $hasExternal) -}}
    {{- fail "database.mode=external requires database.external.host or database.external.existingSecret" -}}
  {{- end -}}
  {{- if and (eq $mode "external") (or $hasPostgresql $hasMysql) -}}
    {{- fail "database.mode=external cannot be combined with postgresql.enabled or mysql.enabled" -}}
  {{- end -}}
  {{- if and (eq $mode "postgresql") (not $hasPostgresql) -}}
    {{- fail "database.mode=postgresql requires postgresql.enabled=true" -}}
  {{- end -}}
  {{- if and (eq $mode "postgresql") (or $hasExternal $hasMysql) -}}
    {{- fail "database.mode=postgresql cannot be combined with database.external or mysql.enabled" -}}
  {{- end -}}
  {{- if and (eq $mode "mysql") (not $hasMysql) -}}
    {{- fail "database.mode=mysql requires mysql.enabled=true" -}}
  {{- end -}}
  {{- if and (eq $mode "mysql") (or $hasExternal $hasPostgresql) -}}
    {{- fail "database.mode=mysql cannot be combined with database.external or postgresql.enabled" -}}
  {{- end -}}
  {{- $mode -}}
{{- end -}}
{{- end -}}

{{- define "strapi.databaseVendor" -}}
{{- $mode := include "strapi.databaseMode" . -}}
{{- if eq $mode "external" -}}
{{- .Values.database.external.vendor | default "postgres" -}}
{{- else if eq $mode "postgresql" -}}
postgres
{{- else if eq $mode "mysql" -}}
mysql
{{- else -}}
sqlite
{{- end -}}
{{- end -}}

{{- define "strapi.dbClient" -}}
{{- $vendor := include "strapi.databaseVendor" . -}}
{{- if eq $vendor "sqlite" -}}sqlite
{{- else if eq $vendor "postgres" -}}postgres
{{- else -}}mysql
{{- end -}}
{{- end -}}

{{- define "strapi.databaseHost" -}}
{{- $mode := include "strapi.databaseMode" . -}}
{{- if eq $mode "external" -}}
{{- .Values.database.external.host -}}
{{- else if eq $mode "postgresql" -}}
{{- printf "%s-postgresql" .Release.Name -}}
{{- else if eq $mode "mysql" -}}
{{- printf "%s-mysql" .Release.Name -}}
{{- else -}}
{{- "" -}}
{{- end -}}
{{- end -}}

{{- define "strapi.databasePort" -}}
{{- $mode := include "strapi.databaseMode" . -}}
{{- if eq $mode "external" -}}
{{- if .Values.database.external.port -}}
{{- .Values.database.external.port | toString -}}
{{- else if eq (.Values.database.external.vendor | default "postgres") "mysql" -}}
3306
{{- else -}}
5432
{{- end -}}
{{- else if eq $mode "postgresql" -}}
5432
{{- else if eq $mode "mysql" -}}
3306
{{- else -}}
{{- "" -}}
{{- end -}}
{{- end -}}

{{- define "strapi.databaseName" -}}
{{- $mode := include "strapi.databaseMode" . -}}
{{- if eq $mode "external" -}}
{{- .Values.database.external.name -}}
{{- else if eq $mode "postgresql" -}}
{{- .Values.postgresql.auth.database -}}
{{- else if eq $mode "mysql" -}}
{{- .Values.mysql.auth.database -}}
{{- else -}}
{{- "" -}}
{{- end -}}
{{- end -}}

{{- define "strapi.databaseUsername" -}}
{{- $mode := include "strapi.databaseMode" . -}}
{{- if eq $mode "external" -}}
{{- .Values.database.external.username -}}
{{- else if eq $mode "postgresql" -}}
{{- .Values.postgresql.auth.username -}}
{{- else if eq $mode "mysql" -}}
{{- .Values.mysql.auth.username -}}
{{- else -}}
{{- "" -}}
{{- end -}}
{{- end -}}

{{- define "strapi.databasePasswordValue" -}}
{{- $mode := include "strapi.databaseMode" . -}}
{{- if eq $mode "external" -}}
{{- .Values.database.external.password -}}
{{- else if eq $mode "postgresql" -}}
{{- .Values.postgresql.auth.password -}}
{{- else if eq $mode "mysql" -}}
{{- .Values.mysql.auth.password -}}
{{- else -}}
{{- "" -}}
{{- end -}}
{{- end -}}

{{- define "strapi.databaseSsl" -}}
{{- if and (eq (include "strapi.databaseMode" .) "external") .Values.database.external.ssl.enabled -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- define "strapi.sqlitePath" -}}
{{- printf "%s/%s" (trimSuffix "/" .Values.database.sqlite.directory) .Values.database.sqlite.filename -}}
{{- end -}}

{{- define "strapi.appSecretName" -}}
{{- if .Values.secrets.existingSecret -}}
{{- .Values.secrets.existingSecret -}}
{{- else -}}
{{- printf "%s-app" (include "strapi.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "strapi.appSecretKey" -}}
{{- $field := .field -}}
{{- if eq $field "appKeys" -}}
{{- if $.Values.secrets.existingSecret -}}{{ $.Values.secrets.existingSecretAppKeysKey }}{{- else -}}app-keys{{- end -}}
{{- else if eq $field "apiTokenSalt" -}}
{{- if $.Values.secrets.existingSecret -}}{{ $.Values.secrets.existingSecretApiTokenSaltKey }}{{- else -}}api-token-salt{{- end -}}
{{- else if eq $field "adminJwtSecret" -}}
{{- if $.Values.secrets.existingSecret -}}{{ $.Values.secrets.existingSecretAdminJwtSecretKey }}{{- else -}}admin-jwt-secret{{- end -}}
{{- else if eq $field "jwtSecret" -}}
{{- if $.Values.secrets.existingSecret -}}{{ $.Values.secrets.existingSecretJwtSecretKey }}{{- else -}}jwt-secret{{- end -}}
{{- else if eq $field "transferTokenSalt" -}}
{{- if $.Values.secrets.existingSecret -}}{{ $.Values.secrets.existingSecretTransferTokenSaltKey }}{{- else -}}transfer-token-salt{{- end -}}
{{- end -}}
{{- end -}}

{{- define "strapi.databaseSecretName" -}}
{{- $mode := include "strapi.databaseMode" . -}}
{{- if and (eq $mode "external") .Values.database.external.existingSecret -}}
{{- .Values.database.external.existingSecret -}}
{{- else if eq $mode "postgresql" -}}
{{- printf "%s-postgresql-auth" .Release.Name -}}
{{- else if eq $mode "mysql" -}}
{{- printf "%s-mysql-auth" .Release.Name -}}
{{- else -}}
{{- printf "%s-database" (include "strapi.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "strapi.databaseSecretKey" -}}
{{- $mode := include "strapi.databaseMode" . -}}
{{- if and (eq $mode "external") .Values.database.external.existingSecret -}}
{{- .Values.database.external.existingSecretPasswordKey -}}
{{- else if eq $mode "postgresql" -}}
user-password
{{- else if eq $mode "mysql" -}}
mysql-user-password
{{- else -}}
database-password
{{- end -}}
{{- end -}}

{{- define "strapi.backupSecretName" -}}
{{- if .Values.backup.s3.existingSecret -}}
{{- .Values.backup.s3.existingSecret -}}
{{- else -}}
{{- printf "%s-backup" (include "strapi.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "strapi.backupEnabled" -}}
{{- if .Values.backup.enabled -}}
  {{- if not .Values.backup.s3.endpoint -}}
    {{- fail "backup.s3.endpoint is required when backup.enabled is true" -}}
  {{- end -}}
  {{- if not .Values.backup.s3.bucket -}}
    {{- fail "backup.s3.bucket is required when backup.enabled is true" -}}
  {{- end -}}
  {{- if and .Values.backup.s3.credentialsFromPodIdentity (not .Values.backup.s3.region) -}}
    {{- fail "backup.s3.region is required when backup.s3.credentialsFromPodIdentity is true" -}}
  {{- end -}}
  {{- if and .Values.backup.s3.credentialsFromPodIdentity (not .Values.backup.serviceAccount.create) (not .Values.backup.serviceAccount.name) -}}
    {{- fail "backup.serviceAccount.name is required when workload identity is enabled and backup.serviceAccount.create is false" -}}
  {{- end -}}
  {{- if and (not .Values.backup.s3.credentialsFromPodIdentity) (not .Values.backup.s3.existingSecret) (or (not .Values.backup.s3.accessKey) (not .Values.backup.s3.secretKey)) -}}
    {{- fail "backup requires either backup.s3.existingSecret or both backup.s3.accessKey and backup.s3.secretKey" -}}
  {{- end -}}
  {{- if and (eq (include "strapi.databaseMode" .) "sqlite") (not .Values.persistence.enabled) -}}
    {{- fail "backup for sqlite mode requires persistence.enabled=true" -}}
  {{- end -}}
true
{{- end -}}
{{- end -}}

{{- define "strapi.backupDatabaseHost" -}}
{{- if .Values.backup.database.host -}}
{{- .Values.backup.database.host -}}
{{- else -}}
{{- include "strapi.databaseHost" . -}}
{{- end -}}
{{- end -}}

{{- define "strapi.backupDatabasePort" -}}
{{- if .Values.backup.database.port -}}
{{- .Values.backup.database.port | toString -}}
{{- else -}}
{{- include "strapi.databasePort" . -}}
{{- end -}}
{{- end -}}

{{- define "strapi.backupDatabaseName" -}}
{{- if .Values.backup.database.name -}}
{{- .Values.backup.database.name -}}
{{- else -}}
{{- include "strapi.databaseName" . -}}
{{- end -}}
{{- end -}}

{{- define "strapi.backupDatabaseUsername" -}}
{{- if .Values.backup.database.username -}}
{{- .Values.backup.database.username -}}
{{- else -}}
{{- include "strapi.databaseUsername" . -}}
{{- end -}}
{{- end -}}

{{- define "strapi.backupDatabasePasswordSecretName" -}}
{{- if .Values.backup.database.existingSecret -}}
{{- .Values.backup.database.existingSecret -}}
{{- else -}}
{{- include "strapi.databaseSecretName" . -}}
{{- end -}}
{{- end -}}

{{- define "strapi.backupDatabasePasswordSecretKey" -}}
{{- if .Values.backup.database.existingSecret -}}
{{- .Values.backup.database.existingSecretPasswordKey -}}
{{- else -}}
{{- include "strapi.databaseSecretKey" . -}}
{{- end -}}
{{- end -}}

{{- define "strapi.emailSecretName" -}}
{{- if eq .Values.strapi.email.provider "smtp" -}}
{{- if .Values.strapi.email.smtp.existingSecret -}}
{{- .Values.strapi.email.smtp.existingSecret -}}
{{- else -}}
{{- printf "%s-email" (include "strapi.fullname" .) -}}
{{- end -}}
{{- else if eq .Values.strapi.email.provider "sendgrid" -}}
{{- if .Values.strapi.email.sendgrid.existingSecret -}}
{{- .Values.strapi.email.sendgrid.existingSecret -}}
{{- else -}}
{{- printf "%s-email" (include "strapi.fullname" .) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "strapi.uploadS3SecretName" -}}
{{- if .Values.strapi.upload.s3.existingSecret -}}
{{- .Values.strapi.upload.s3.existingSecret -}}
{{- else -}}
{{- printf "%s-upload-s3" (include "strapi.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "strapi.uploadCloudinarySecretName" -}}
{{- if .Values.strapi.upload.cloudinary.existingSecret -}}
{{- .Values.strapi.upload.cloudinary.existingSecret -}}
{{- else -}}
{{- printf "%s-upload-cloudinary" (include "strapi.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "strapi.replicaCount" -}}
{{- $count := .Values.replicaCount | default 1 -}}
{{- $uploadProvider := .Values.strapi.upload.provider | default "local" -}}
{{- $s3Enabled := .Values.strapi.upload.s3.enabled | default false -}}
{{- $cloudinaryEnabled := .Values.strapi.upload.cloudinary.enabled | default false -}}
{{- if and (gt ($count | int) 1) (eq $uploadProvider "local") -}}
{{- fail "Multi-replica deployment requires S3 or Cloudinary upload provider. Set strapi.upload.provider to 'aws-s3' or 'cloudinary' and configure credentials, or set replicaCount to 1." -}}
{{- end -}}
{{- if and (gt ($count | int) 1) (eq $uploadProvider "aws-s3") (not $s3Enabled) -}}
{{- fail "Multi-replica with S3 upload provider requires strapi.upload.s3.enabled=true" -}}
{{- end -}}
{{- if and (gt ($count | int) 1) (eq $uploadProvider "cloudinary") (not $cloudinaryEnabled) -}}
{{- fail "Multi-replica with Cloudinary upload provider requires strapi.upload.cloudinary.enabled=true" -}}
{{- end -}}
{{- $count -}}
{{- end -}}

{{- define "strapi.renderAnnotations" -}}
{{- $annotations := deepCopy (.root.Values.commonAnnotations | default dict) -}}
{{- with .specific -}}
  {{- $annotations = mergeOverwrite $annotations . -}}
{{- end -}}
{{- with $annotations }}
annotations:
{{ toYaml . | nindent 2 }}
{{- end -}}
{{- end -}}


{{- define "strapi.backupServiceAccountName" -}}
{{- default (printf "%s-backup" (include "strapi.fullname" .)) .Values.backup.serviceAccount.name -}}
{{- end -}}

{{- define "strapi.applicationCredentialPayload" -}}
{{- $payload := dict -}}
{{- $backup := printf "%s-backup" (include "strapi.fullname" .) -}}
{{- range (splitList "\n---" (include (print $.Template.BasePath "/secret.yaml") .)) -}}
  {{- $secret := . | fromYaml -}}
  {{- if and (eq ($secret.kind | default "") "Secret") (ne $secret.metadata.name $backup) -}}
    {{- $_ := set $payload $secret.metadata.name ($secret.data | default dict) -}}
  {{- end -}}
{{- end -}}
{{- toJson $payload -}}
{{- end -}}
