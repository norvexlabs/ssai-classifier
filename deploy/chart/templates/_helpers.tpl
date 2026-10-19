{{/* Refuses to render without the `stowage:` block: a chart not installed by its installer. */}}
{{- define "ext.requireStowage" -}}
{{- if not .Values.stowage -}}
{{- fail "stowage values are not set: install a release shipped by stowage, with its installer's k8s install" -}}
{{- end -}}
{{- end -}}

{{- define "ext.image" -}}
{{- include "ext.requireStowage" .root -}}
{{- $img := required (printf "stowage.images.%s is not set" .key) (index (required "stowage.images is not set" .root.Values.stowage.images) .key) -}}
{{- printf "%s/%s@%s" (required "stowage.registry is not set" .root.Values.stowage.registry) $img.repository $img.digest -}}
{{- end -}}

{{- define "ext.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}
