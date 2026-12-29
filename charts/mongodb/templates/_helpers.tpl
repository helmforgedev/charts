{{/* SPDX-License-Identifier: Apache-2.0 */}}
{{/*
Expand the name of the chart.
*/}}
{{- define "mongodb.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Validate cross-field settings that JSON Schema cannot express.
*/}}
{{- define "mongodb.validate" -}}
{{- if and .Values.persistence.existingClaim (ne .Values.architecture "standalone") -}}
{{- fail "persistence.existingClaim is supported only when architecture is standalone" -}}
{{- end -}}
{{- if and .Values.arbiter.enabled (ne .Values.architecture "replicaset") -}}
{{- fail "arbiter.enabled is supported only when architecture is replicaset" -}}
{{- end -}}
{{- if and .Values.arbiter.enabled (or (lt (int .Values.replicaSet.members) 2) (gt (int .Values.replicaSet.members) 6) (ne (mod (int .Values.replicaSet.members) 2) 0)) -}}
{{- fail "arbiter.enabled requires an even replicaSet.members value between 2 and 6" -}}
{{- end -}}
{{- end -}}

{{/*
Fully qualified app name.
*/}}
{{- define "mongodb.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Chart label.
*/}}
{{- define "mongodb.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Common labels.
*/}}
{{- define "mongodb.labels" -}}
helm.sh/chart: {{ include "mongodb.chart" . }}
{{ include "mongodb.selectorLabels" . }}
app.kubernetes.io/version: {{ .Values.image.tag | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: helmforge
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/*
Selector labels.
*/}}
{{- define "mongodb.selectorLabels" -}}
app.kubernetes.io/name: {{ include "mongodb.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/*
Service account name.
*/}}
{{- define "mongodb.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{ default (include "mongodb.fullname" .) .Values.serviceAccount.name }}
{{- else -}}
{{ default "default" .Values.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Headless service name (for StatefulSet DNS).
*/}}
{{- define "mongodb.headlessServiceName" -}}
{{- printf "%s-headless" (include "mongodb.fullname" .) -}}
{{- end -}}

{{/*
Arbiter StatefulSet name.
*/}}
{{- define "mongodb.arbiterName" -}}
{{- printf "%s-arbiter" (include "mongodb.fullname" . | trunc 46 | trimSuffix "-") -}}
{{- end -}}

{{/*
Arbiter headless service name.
*/}}
{{- define "mongodb.arbiterHeadlessServiceName" -}}
{{- printf "%s-headless" (include "mongodb.arbiterName" .) -}}
{{- end -}}

{{/*
Auth secret name.
*/}}
{{- define "mongodb.secretName" -}}
{{- if .Values.auth.existingSecret -}}
{{- .Values.auth.existingSecret -}}
{{- else -}}
{{- include "mongodb.fullname" . -}}
{{- end -}}
{{- end -}}

{{/*
KeyFile secret name.
*/}}
{{- define "mongodb.keySecretName" -}}
{{- if .Values.auth.existingKeySecret -}}
{{- .Values.auth.existingKeySecret -}}
{{- else -}}
{{- printf "%s-keyfile" (include "mongodb.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if any initdb scripts should be mounted (manual scripts, configmap, or auth.users).
*/}}
{{- define "mongodb.hasInitdbScripts" -}}
{{- if or .Values.initdbScripts .Values.initdbScriptsConfigMap .Values.auth.users -}}true{{- end -}}
{{- end -}}

{{/*
Init scripts ConfigMap name.
*/}}
{{- define "mongodb.initdbScriptsConfigMap" -}}
{{- if .Values.initdbScriptsConfigMap -}}
{{- .Values.initdbScriptsConfigMap -}}
{{- else -}}
{{- printf "%s-initdb" (include "mongodb.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/*
Mongod config ConfigMap name.
*/}}
{{- define "mongodb.configConfigMap" -}}
{{- printf "%s-config" (include "mongodb.fullname" .) -}}
{{- end -}}

{{/*
Return true if architecture is standalone.
*/}}
{{- define "mongodb.isStandalone" -}}
{{- if eq .Values.architecture "standalone" -}}true{{- end -}}
{{- end -}}

{{/*
Return true if architecture is replicaset.
*/}}
{{- define "mongodb.isReplicaSet" -}}
{{- if eq .Values.architecture "replicaset" -}}true{{- end -}}
{{- end -}}

{{/*
Return true if architecture is sharded.
*/}}
{{- define "mongodb.isSharded" -}}
{{- if eq .Values.architecture "sharded" -}}true{{- end -}}
{{- end -}}

{{/*
Return true if keyFile is needed (replicaset or sharded with auth).
*/}}
{{- define "mongodb.needsKeyFile" -}}
{{- if and .Values.auth.enabled (or (include "mongodb.isReplicaSet" .) (include "mongodb.isSharded" .)) -}}true{{- end -}}
{{- end -}}

{{- define "mongodb.backupSecretName" -}}
{{- if .Values.backup.s3.existingSecret -}}
{{- .Values.backup.s3.existingSecret -}}
{{- else -}}
{{- printf "%s-backup" (include "mongodb.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "mongodb.backupEnabled" -}}
{{- if .Values.backup.enabled -}}
  {{- if not .Values.backup.s3.endpoint -}}
    {{- fail "backup.s3.endpoint is required when backup.enabled is true" -}}
  {{- end -}}
  {{- if not .Values.backup.s3.bucket -}}
    {{- fail "backup.s3.bucket is required when backup.enabled is true" -}}
  {{- end -}}
  {{- if and (not .Values.backup.s3.credentialsFromPodIdentity) (not .Values.backup.s3.existingSecret) (or (not .Values.backup.s3.accessKey) (not .Values.backup.s3.secretKey)) -}}
    {{- fail "backup requires either backup.s3.existingSecret or both backup.s3.accessKey and backup.s3.secretKey when credentialsFromPodIdentity is false" -}}
  {{- end -}}
  {{- if and .Values.backup.s3.credentialsFromPodIdentity (not .Values.backup.s3.region) -}}
    {{- fail "backup.s3.region is required when backup.s3.credentialsFromPodIdentity is true" -}}
  {{- end -}}
true
{{- end -}}
{{- end -}}

{{- define "mongodb.backupHost" -}}
{{- if include "mongodb.isSharded" . -}}
{{- printf "%s-mongos" (include "mongodb.fullname" .) -}}
{{- else -}}
{{- include "mongodb.fullname" . -}}
{{- end -}}
{{- end -}}

{{- define "mongodb.backupPort" -}}
{{- if include "mongodb.isSharded" . -}}
{{- .Values.sharded.mongos.port | toString -}}
{{- else -}}
{{- .Values.service.port | toString -}}
{{- end -}}
{{- end -}}

{{/*
Replica count for data members.
*/}}
{{- define "mongodb.replicaCount" -}}
{{- if include "mongodb.isStandalone" . -}}
1
{{- else if include "mongodb.isReplicaSet" . -}}
{{- .Values.replicaSet.members | default 3 -}}
{{- else -}}
1
{{- end -}}
{{- end -}}

{{/*
Render a probe. Helm merges user values into the defaults, so an exec or other
handler set by the user also carries the default tcpSocket. Kubernetes accepts
only one handler per probe, so the user's handler takes precedence. A null exec
left over from earlier workarounds is dropped.
*/}}
{{- define "mongodb.probe" -}}
{{- $probe := . -}}
{{- $handlers := list -}}
{{- range $handler := list "exec" "httpGet" "grpc" -}}
{{- if get $probe $handler -}}
{{- $handlers = append $handlers $handler -}}
{{- end -}}
{{- end -}}
{{- if gt (len $handlers) 1 -}}
{{- fail (printf "a probe accepts only one handler, got: %s" (join ", " $handlers)) -}}
{{- else if $handlers -}}
{{- omit . "tcpSocket" | toYaml -}}
{{- else -}}
{{- omit . "exec" | toYaml -}}
{{- end -}}
{{- end -}}

{{/*
MongoDB exporter command.
*/}}
{{- define "mongodb.exporter.mongoUrl" -}}
{{- if eq .Values.auth.enabled true -}}
- "--mongodb.uri=mongodb://$(MONGO_INITDB_ROOT_USERNAME):$(MONGO_INITDB_ROOT_PASSWORD)@localhost:{{ .Values.port }}/admin"
{{- else -}}
- "--mongodb.uri=mongodb://localhost:{{ .Values.port }}/admin"
{{- end -}}
{{- end -}}


{{/*
Common mongod args.
*/}}
{{- define "mongodb.mongodArgs" -}}
{{- if include "mongodb.isReplicaSet" . -}}
- "--replSet"
- {{ .Values.replicaSet.name | quote }}
- "--bind_ip_all"
- "--port"
- {{ .Values.port | quote }}
{{- if include "mongodb.needsKeyFile" . }}
- "--keyFile"
- "/etc/mongodb/keyfile/replica-set-key"
{{- end -}}

{{- else if include "mongodb.isStandalone" . -}}
- "--bind_ip_all"
- "--port"
- {{ .Values.port | quote }}
{{- end -}}
{{- end -}}

{{/*
Merge pod security defaults in the template so upgrades with --reuse-values
receive new safe keys while explicit operator values remain authoritative.
*/}}
{{- define "mongodb.podSecurityContext" -}}
{{- $defaults := dict
  "seccompProfile" (dict "type" "RuntimeDefault")
-}}
{{- toYaml (mergeOverwrite (deepCopy $defaults) (default (dict) .Values.podSecurityContext)) -}}
{{- end -}}

{{/*
Keep the StatefulSet claim-template size immutable during upgrades. Kubernetes
rejects changes to volumeClaimTemplates; operators resize the bound PVCs
directly and the chart preserves the already-applied template value.
Accepts root, name, and fallback.
*/}}
{{- define "mongodb.statefulSetStorage" -}}
{{- $existing := default (dict) (lookup "apps/v1" "StatefulSet" .root.Release.Namespace .name) -}}
{{- $claims := dig "spec" "volumeClaimTemplates" (list) $existing -}}
{{- if gt (len $claims) 0 -}}
{{- dig "spec" "resources" "requests" "storage" .fallback (index $claims 0) -}}
{{- else -}}
{{- .fallback -}}
{{- end -}}
{{- end -}}

{{/*
Pod template for MongoDB members (used by standalone and replicaset StatefulSets).
Accepts a dict with: root (top-level context), component (string: "mongodb" or "mongos" etc.)
*/}}
{{- define "mongodb.podTemplate" -}}
metadata:
  labels:
    {{- include "mongodb.selectorLabels" .root | nindent 4 }}
    app.kubernetes.io/component: {{ .component }}
  {{- with .root.Values.podLabels }}
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- include "mongodb.renderAnnotations" (dict "root" .root "specific" .root.Values.podAnnotations) | nindent 2 }}
spec:
  enableServiceLinks: {{ .root.Values.enableServiceLinks | default false }}
  {{- with .root.Values.imagePullSecrets }}
  imagePullSecrets:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  serviceAccountName: {{ include "mongodb.serviceAccountName" .root }}
  automountServiceAccountToken: {{ if hasKey .root.Values "automountServiceAccountToken" }}{{ .root.Values.automountServiceAccountToken }}{{ else }}false{{ end }}
  terminationGracePeriodSeconds: {{ .root.Values.terminationGracePeriodSeconds }}
  securityContext:
    {{- include "mongodb.podSecurityContext" .root | nindent 4 }}
  {{- with .root.Values.nodeSelector }}
  nodeSelector:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .root.Values.affinity }}
  affinity:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .root.Values.tolerations }}
  tolerations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .root.Values.topologySpreadConstraints }}
  topologySpreadConstraints:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .root.Values.priorityClassName }}
  priorityClassName: {{ . }}
  {{- end }}
  {{- if include "mongodb.isReplicaSet" .root }}
  initContainers:
    - name: init-keyfile
      image: "{{ .root.Values.image.repository }}:{{ .root.Values.image.tag }}"
      imagePullPolicy: {{ .root.Values.image.pullPolicy }}
      command:
        - bash
        - -c
        - |
          set -e
          cp /etc/mongodb/keyfile-readonly/replica-set-key /etc/mongodb/keyfile/replica-set-key
          chmod 400 /etc/mongodb/keyfile/replica-set-key
          if [ "$(id -u)" = "0" ]; then
            chown 999:999 /etc/mongodb/keyfile/replica-set-key
          fi
      {{- with .root.Values.initContainerSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .root.Values.initContainerResources }}
      resources:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      volumeMounts:
        - name: keyfile-readonly
          mountPath: /etc/mongodb/keyfile-readonly
          readOnly: true
        - name: keyfile
          mountPath: /etc/mongodb/keyfile
  {{- end }}
  containers:
    - name: mongod
      image: "{{ .root.Values.image.repository }}:{{ .root.Values.image.tag }}"
      imagePullPolicy: {{ .root.Values.image.pullPolicy }}
      {{- if or (include "mongodb.isReplicaSet" .root) (include "mongodb.isStandalone" .root) }}
      args:
        {{- include "mongodb.mongodArgs" .root | nindent 8 }}
      {{- end }}
      ports:
        - name: mongodb
          containerPort: {{ .root.Values.port }}
          protocol: TCP
      env:
        {{- if .root.Values.auth.enabled }}
        - name: MONGO_INITDB_ROOT_USERNAME
          valueFrom:
            secretKeyRef:
              name: {{ include "mongodb.secretName" .root }}
              key: mongodb-root-username
        - name: MONGO_INITDB_ROOT_PASSWORD
          valueFrom:
            secretKeyRef:
              name: {{ include "mongodb.secretName" .root }}
              key: mongodb-root-password
        {{- end }}
        {{- with .root.Values.initdbDatabase }}
        - name: MONGO_INITDB_DATABASE
          value: {{ . | quote }}
        {{- end }}
        {{- with .root.Values.extraEnv }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      {{- with .root.Values.livenessProbe }}
      livenessProbe:
        {{- include "mongodb.probe" . | nindent 8 }}
      {{- end }}
      {{- with .root.Values.readinessProbe }}
      readinessProbe:
        {{- include "mongodb.probe" . | nindent 8 }}
      {{- end }}
      {{- with .root.Values.startupProbe }}
      startupProbe:
        {{- include "mongodb.probe" . | nindent 8 }}
      {{- end }}
      {{- with (.resources | default .root.Values.resources) }}
      resources:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .root.Values.securityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      volumeMounts:
        - name: data
          mountPath: /data/db
        {{- if .root.Values.config }}
        - name: config
          mountPath: /etc/mongo/mongod.conf
          subPath: mongod.conf
          readOnly: true
        {{- end }}
        {{- if include "mongodb.hasInitdbScripts" .root }}
        - name: initdb-scripts
          mountPath: /docker-entrypoint-initdb.d
          readOnly: true
        {{- end }}
        {{- if include "mongodb.needsKeyFile" .root }}
        - name: keyfile
          mountPath: /etc/mongodb/keyfile
          readOnly: true
        {{- end }}
        {{- with .root.Values.extraVolumeMounts }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
    {{- if .root.Values.metrics.enabled }}
    - name: exporter
      image: "{{ .root.Values.metrics.image.repository }}:{{ .root.Values.metrics.image.tag }}"
      imagePullPolicy: {{ .root.Values.metrics.image.pullPolicy }}
      args:
        {{ include "mongodb.exporter.mongoUrl" .root  }}
        - "--web.listen-address=:{{ .root.Values.metrics.port }}"
        - "--collect-all"
        {{- with .root.Values.metrics.extraArgs }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      {{- if .root.Values.auth.enabled }}
      env:
        - name: MONGO_INITDB_ROOT_USERNAME
          valueFrom:
            secretKeyRef:
              name: {{ include "mongodb.secretName" .root }}
              key: mongodb-root-username
        - name: MONGO_INITDB_ROOT_PASSWORD
          valueFrom:
            secretKeyRef:
              name: {{ include "mongodb.secretName" .root }}
              key: mongodb-root-password
      {{- end }}
      ports:
        - name: metrics
          containerPort: {{ .root.Values.metrics.port }}
          protocol: TCP
      livenessProbe:
        httpGet:
          path: /
          port: metrics
        initialDelaySeconds: 15
      {{- with .root.Values.metrics.resources }}
      resources:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .root.Values.securityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
    {{- end }}
  volumes:
    {{- if .root.Values.config }}
    - name: config
      configMap:
        name: {{ include "mongodb.configConfigMap" .root }}
    {{- end }}
    {{- if include "mongodb.hasInitdbScripts" .root }}
    - name: initdb-scripts
      configMap:
        name: {{ include "mongodb.initdbScriptsConfigMap" .root }}
    {{- end }}
    {{- if include "mongodb.needsKeyFile" .root }}
    - name: keyfile-readonly
      secret:
        secretName: {{ include "mongodb.keySecretName" .root }}
        defaultMode: {{ .root.Values.auth.replicaSetKeySecretPermissions }}
    - name: keyfile
      emptyDir: {}
    {{- end }}
    {{- if not .root.Values.persistence.enabled }}
    - name: data
      emptyDir: {}
    {{- end }}
    {{- with .root.Values.extraVolumes }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
{{- end -}}

{{/*
Render merged annotations: root.Values.commonAnnotations and specific annotations.
Usage: {{- include "mongodb.renderAnnotations" (dict "root" . "specific" .Values.service.annotations) | nindent 2 }}
*/}}
{{- define "mongodb.renderAnnotations" -}}
{{- $root := .root | default . -}}
{{- $specific := .specific | default dict -}}
{{- $annotations := merge (deepCopy $specific) (deepCopy ($root.Values.commonAnnotations | default dict)) -}}
{{- with $annotations }}
annotations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Backup — dedicated ServiceAccount name */}}
{{- define "mongodb.backupServiceAccountName" -}}
{{- if .Values.backup.serviceAccount.create -}}
{{- default (printf "%s-backup" (include "mongodb.fullname" .)) .Values.backup.serviceAccount.name -}}
{{- else -}}
{{- required "mongodb: backup.serviceAccount.name is required when backup.serviceAccount.create is false" .Values.backup.serviceAccount.name -}}
{{- end -}}
{{- end -}}
