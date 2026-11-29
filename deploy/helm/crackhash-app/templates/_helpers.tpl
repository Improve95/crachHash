{{- define "crackhash.selectorLabels" -}}
app: {{ required "Set name using an application values file" .Values.name | quote }}
env: {{ .Values.environment | quote }}
{{- end -}}

{{- define "crackhash.labels" -}}
{{ include "crackhash.selectorLabels" . }}
app.kubernetes.io/name: {{ .Values.name | quote }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service | quote }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | quote }}
{{- end -}}
