{{/* SPDX-License-Identifier: Apache-2.0 */}}
{{- define "sonarqube.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "sonarqube.fullname" -}}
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

{{- define "sonarqube.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "sonarqube.selectorLabels" -}}
app.kubernetes.io/name: {{ include "sonarqube.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "sonarqube.labels" -}}
helm.sh/chart: {{ include "sonarqube.chart" . }}
{{ include "sonarqube.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}

app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: sonarqube
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "sonarqube.renderAnnotations" -}}
{{- $common := deepCopy (.root.Values.commonAnnotations | default dict) -}}
{{- $specific := .specific | default dict -}}
{{- $annotations := mergeOverwrite $common $specific -}}
{{- with $annotations }}
annotations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "sonarqube.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "sonarqube.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{- define "sonarqube.image" -}}
{{- printf "%s:%s" .Values.image.repository .Values.image.tag }}
{{- end }}

{{- define "sonarqube.configMapName" -}}
{{- printf "%s-config" (include "sonarqube.fullname" .) }}
{{- end }}

{{- define "sonarqube.secretName" -}}
{{- printf "%s-secrets" (include "sonarqube.fullname" .) }}
{{- end }}

{{- define "sonarqube.postgresqlFullname" -}}
{{- if .Values.postgresql.fullnameOverride -}}
{{- .Values.postgresql.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default "postgresql" .Values.postgresql.nameOverride -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end }}

{{- define "sonarqube.postgresqlHost" -}}
{{- printf "%s.%s.svc.%s" (include "sonarqube.postgresqlFullname" .) .Release.Namespace .Values.clusterDomain -}}
{{- end }}

{{- define "sonarqube.postgresqlJdbcUrl" -}}
{{- $service := .Values.postgresql.service | default dict -}}
{{- $port := get $service "port" | default 5432 -}}
{{- printf "jdbc:postgresql://%s:%v/%s" (include "sonarqube.postgresqlHost" .) $port .Values.postgresql.auth.database -}}
{{- end }}

{{- define "sonarqube.postgresqlPort" -}}
{{- $service := .Values.postgresql.service | default dict -}}
{{- get $service "port" | default 5432 -}}
{{- end }}

{{- define "sonarqube.databaseMode" -}}
{{- if eq .Values.sonarqube.databaseMode "auto" -}}
  {{- if or .Values.database.external.jdbcUrl .Values.database.external.existingSecret (and .Values.externalSecrets.enabled .Values.externalSecrets.database.enabled) .Values.database.external.password -}}
external
  {{- else if .Values.postgresql.enabled -}}
postgresql
  {{- else -}}
embedded
  {{- end -}}
{{- else -}}
{{- .Values.sonarqube.databaseMode -}}
{{- end -}}
{{- end }}

{{- define "sonarqube.dataClaimName" -}}
{{- default (printf "%s-data" (include "sonarqube.fullname" .)) .Values.persistence.data.existingClaim }}
{{- end }}

{{- define "sonarqube.extensionsClaimName" -}}
{{- default (printf "%s-extensions" (include "sonarqube.fullname" .)) .Values.persistence.extensions.existingClaim }}
{{- end }}

{{- define "sonarqube.logsClaimName" -}}
{{- default (printf "%s-logs" (include "sonarqube.fullname" .)) .Values.persistence.logs.existingClaim }}
{{- end }}

{{- define "sonarqube.databaseSecretName" -}}
{{- $mode := include "sonarqube.databaseMode" . -}}
{{- if eq $mode "postgresql" -}}
{{- if .Values.postgresql.auth.existingSecret -}}
{{- .Values.postgresql.auth.existingSecret -}}
{{- else -}}
{{- printf "%s-auth" (include "sonarqube.postgresqlFullname" .) -}}
{{- end -}}
{{- else if and .Values.externalSecrets.enabled .Values.externalSecrets.database.enabled .Values.externalSecrets.database.targetName -}}
{{- .Values.externalSecrets.database.targetName -}}
{{- else if and .Values.externalSecrets.enabled .Values.externalSecrets.database.enabled -}}
{{- printf "%s-database" (include "sonarqube.fullname" .) -}}
{{- else if .Values.database.external.existingSecret -}}
{{- .Values.database.external.existingSecret -}}
{{- else -}}
{{- include "sonarqube.secretName" . -}}
{{- end -}}
{{- end }}

{{- define "sonarqube.databaseSecretKey" -}}
{{- $mode := include "sonarqube.databaseMode" . -}}
{{- if eq $mode "postgresql" -}}
{{- .Values.postgresql.auth.existingSecretUserPasswordKey | default "user-password" -}}
{{- else -}}
{{- .Values.database.external.existingSecretPasswordKey -}}
{{- end -}}
{{- end }}

{{- define "sonarqube.monitoringSecretName" -}}
{{- if and .Values.externalSecrets.enabled .Values.externalSecrets.monitoringPasscode.enabled .Values.externalSecrets.monitoringPasscode.targetName -}}
{{- .Values.externalSecrets.monitoringPasscode.targetName -}}
{{- else if and .Values.externalSecrets.enabled .Values.externalSecrets.monitoringPasscode.enabled -}}
{{- printf "%s-monitoring" (include "sonarqube.fullname" .) -}}
{{- else if .Values.sonarqube.existingMonitoringPasscodeSecret -}}
{{- .Values.sonarqube.existingMonitoringPasscodeSecret -}}
{{- else -}}
{{- include "sonarqube.secretName" . -}}
{{- end -}}
{{- end }}

{{- define "sonarqube.monitoringSecretKey" -}}
{{- .Values.sonarqube.existingMonitoringPasscodeSecretKey -}}
{{- end }}

{{- define "sonarqube.communityBranchJarUrl" -}}
{{- if .Values.communityBranchPlugin.jarUrl -}}
{{- .Values.communityBranchPlugin.jarUrl -}}
{{- else -}}
{{- printf "https://github.com/mc1arke/sonarqube-community-branch-plugin/releases/download/%s/sonarqube-community-branch-plugin-%s.jar" .Values.communityBranchPlugin.version .Values.communityBranchPlugin.version -}}
{{- end -}}
{{- end }}

{{- define "sonarqube.communityBranchWebappUrl" -}}
{{- if .Values.communityBranchPlugin.webappUrl -}}
{{- .Values.communityBranchPlugin.webappUrl -}}
{{- else -}}
{{- printf "https://github.com/mc1arke/sonarqube-community-branch-plugin/releases/download/%s/sonarqube-webapp.zip" .Values.communityBranchPlugin.version -}}
{{- end -}}
{{- end }}

{{- define "sonarqube.communityBranchJarName" -}}
{{- printf "sonarqube-community-branch-plugin-%s.jar" .Values.communityBranchPlugin.version }}
{{- end }}

{{- define "sonarqube.communityBranchJarSha256" -}}
{{- if .Values.communityBranchPlugin.jarSha256 -}}
{{- .Values.communityBranchPlugin.jarSha256 -}}
{{- else if eq .Values.communityBranchPlugin.version "26.11.0" -}}
5f56fa2a94d0a1de7d1d7aee0a8b5451d2ce3d41a8eaa0611003c6e889049e40
{{- else -}}
{{- fail "communityBranchPlugin.jarSha256 is required when communityBranchPlugin.version is not 26.11.0" -}}
{{- end -}}
{{- end }}

{{- define "sonarqube.communityBranchWebappSha256" -}}
{{- if .Values.communityBranchPlugin.webappSha256 -}}
{{- .Values.communityBranchPlugin.webappSha256 -}}
{{- else if eq .Values.communityBranchPlugin.version "26.11.0" -}}
41cdf93de9ddc94cc55a047229f7c462f75cdf1afadee5b2aaf98b906eba0dee
{{- else -}}
{{- fail "communityBranchPlugin.webappSha256 is required when communityBranchPlugin.version is not 26.11.0" -}}
{{- end -}}
{{- end }}

{{- define "sonarqube.configData" -}}
sonar.properties: |
  {{- if .Values.sonarqube.context }}
  sonar.web.context={{ .Values.sonarqube.context }}
  {{- end }}
  {{- if .Values.communityBranchPlugin.enabled }}
  sonar.web.javaAdditionalOpts=-javaagent:/opt/sonarqube/extensions/plugins/{{ include "sonarqube.communityBranchJarName" . }}=web
  sonar.ce.javaAdditionalOpts=-javaagent:/opt/sonarqube/extensions/plugins/{{ include "sonarqube.communityBranchJarName" . }}=ce
  {{- end }}
  {{- range $key, $value := .Values.sonarqube.sonarProperties }}
  {{ $key }}={{ $value }}
  {{- end }}
{{- end -}}

{{- define "sonarqube.credentialsPayload" -}}
{{- $databaseMode := include "sonarqube.databaseMode" . -}}
{{- $needsDbSecret := and (eq $databaseMode "external") (not .Values.database.external.existingSecret) (not (and .Values.externalSecrets.enabled .Values.externalSecrets.database.enabled)) .Values.database.external.password -}}
{{- $needsMonitoringSecret := and .Values.sonarqube.monitoringPasscode (not .Values.sonarqube.existingMonitoringPasscodeSecret) (not (and .Values.externalSecrets.enabled .Values.externalSecrets.monitoringPasscode.enabled)) -}}
{{- if $needsDbSecret }}
{{ .Values.database.external.existingSecretPasswordKey }}: {{ .Values.database.external.password | quote }}
{{- end }}
{{- if $needsMonitoringSecret }}
{{ .Values.sonarqube.existingMonitoringPasscodeSecretKey }}: {{ .Values.sonarqube.monitoringPasscode | quote }}
{{- end }}
{{- end -}}

{{- define "sonarqube.probePath" -}}
{{- $root := .root -}}
{{- $path := .path | default "/" -}}
{{- $context := trimSuffix "/" ($root.Values.sonarqube.context | default "") -}}
{{- if and $context (not (or (eq $path $context) (hasPrefix (printf "%s/" $context) $path))) -}}
{{- printf "%s%s" $context $path -}}
{{- else -}}
{{- $path -}}
{{- end -}}
{{- end }}

{{- define "sonarqube.externalSecretDataItem" -}}
- secretKey: {{ .secretKey | quote }}
  remoteRef:
    {{- if not .remoteRef.key }}
    {{- fail (printf "%s.key is required when %s=true" .remoteRefName .enabledName) }}
    {{- end }}
    key: {{ .remoteRef.key | quote }}
    {{- with .remoteRef.property }}
    property: {{ . | quote }}
    {{- end }}
    {{- with .remoteRef.version }}
    version: {{ . | quote }}
    {{- end }}
    {{- with .remoteRef.decodingStrategy }}
    decodingStrategy: {{ . | quote }}
    {{- end }}
    {{- with .remoteRef.conversionStrategy }}
    conversionStrategy: {{ . | quote }}
    {{- end }}
{{- end }}

{{- define "sonarqube.validate" -}}
{{- $mode := include "sonarqube.databaseMode" . -}}
{{- if gt (.Values.replicaCount | int) 1 -}}
{{- fail "replicaCount greater than 1 is unsupported for this SonarQube Community chart" -}}
{{- end -}}
{{- if not (has .Values.sonarqube.databaseMode (list "auto" "embedded" "external" "postgresql")) -}}
{{- fail "sonarqube.databaseMode must be auto, embedded, external, or postgresql" -}}
{{- end -}}
{{- if and (eq .Values.sonarqube.databaseMode "postgresql") (not .Values.postgresql.enabled) -}}
{{- fail "postgresql.enabled must be true when sonarqube.databaseMode=postgresql" -}}
{{- end -}}
{{- if and (eq $mode "external") .Values.postgresql.enabled -}}
{{- fail "postgresql.enabled must be false when SonarQube is configured for external database mode" -}}
{{- end -}}
{{- if eq $mode "external" -}}
  {{- if not .Values.database.external.jdbcUrl -}}
    {{- fail "database.external.jdbcUrl is required when sonarqube.databaseMode=external" -}}
  {{- end -}}
  {{- if not .Values.database.external.username -}}
    {{- fail "database.external.username is required when sonarqube.databaseMode=external" -}}
  {{- end -}}
  {{- if and (not .Values.database.external.password) (not .Values.database.external.existingSecret) (not (and .Values.externalSecrets.enabled .Values.externalSecrets.database.enabled)) -}}
    {{- fail "database.external.password, database.external.existingSecret, or externalSecrets.database.enabled is required when sonarqube.databaseMode=external" -}}
  {{- end -}}
{{- end -}}
{{- if eq $mode "postgresql" -}}
  {{- if not .Values.postgresql.auth.database -}}
    {{- fail "postgresql.auth.database is required when using bundled PostgreSQL" -}}
  {{- end -}}
  {{- if not .Values.postgresql.auth.username -}}
    {{- fail "postgresql.auth.username is required when using bundled PostgreSQL" -}}
  {{- end -}}
{{- end -}}
{{- if and .Values.gatewayAPI.enabled (empty .Values.gatewayAPI.parentRefs) -}}
{{- fail "gatewayAPI.parentRefs must contain at least one parentRef when gatewayAPI.enabled=true" -}}
{{- end -}}
{{- if and .Values.externalSecrets.database.enabled (not .Values.externalSecrets.enabled) -}}
{{- fail "externalSecrets.enabled must be true when externalSecrets.database.enabled=true" -}}
{{- end -}}
{{- if and .Values.externalSecrets.monitoringPasscode.enabled (not .Values.externalSecrets.enabled) -}}
{{- fail "externalSecrets.enabled must be true when externalSecrets.monitoringPasscode.enabled=true" -}}
{{- end -}}
{{- if .Values.externalSecrets.enabled -}}
  {{- if not .Values.externalSecrets.secretStoreRef.name -}}
    {{- fail "externalSecrets.secretStoreRef.name is required when externalSecrets.enabled=true" -}}
  {{- end -}}
{{- end -}}
{{- if and .Values.metrics.serviceMonitor.enabled (not .Values.sonarqube.monitoringPasscode) (not .Values.sonarqube.existingMonitoringPasscodeSecret) (not (and .Values.externalSecrets.enabled .Values.externalSecrets.monitoringPasscode.enabled)) -}}
{{- fail "a monitoring passcode source is required when metrics.serviceMonitor.enabled=true" -}}
{{- end -}}
{{- if .Values.communityBranchPlugin.enabled -}}
{{- $_ := include "sonarqube.communityBranchJarSha256" . -}}
{{- $_ := include "sonarqube.communityBranchWebappSha256" . -}}
{{- end -}}
{{- end }}
