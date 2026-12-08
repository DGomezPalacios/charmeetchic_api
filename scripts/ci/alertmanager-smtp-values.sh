#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# Genera el values TEMPORAL de Helm con los datos del correo de Alertmanager que NO se versionan (job deploy-aks).
#
#   SMTP_USERNAME=... ALERT_EMAIL_TO=... scripts/ci/alertmanager-smtp-values.sh "$RUNNER_TEMP/alertmanager-smtp.json"
#
#   SMTP_USERNAME   cuenta de Gmail que envía (usuario SMTP y remitente).
#   ALERT_EMAIL_TO  destinatario(s); varios separados por coma.
#
# Escribe un JSON (JSON es YAML válido para Helm) con:
#   - alertmanager.config.global.smtp_auth_username: el usuario SMTP;
#   - alertmanager.templateFiles["charmeetchic-correo-direcciones.tmpl"]: las plantillas "charmeetchic.email.from" y
#     "charmeetchic.email.to" que usa el receptor email de kube-prometheus-stack-values.yaml.
# Son MAPAS, así que Helm los mezcla con los values del repositorio sin reemplazar ninguna lista (receivers, routes).
# La contraseña NO pasa por aquí: va en el Secret alertmanager-smtp (smtp_auth_password_file).
#
# Las direcciones se validan antes de escribirlas: solo caracteres de un correo, así no pueden romper el JSON ni
# inyectar plantillas. El archivo se crea con permisos 600 y el script no imprime ningún valor.
# -----------------------------------------------------------------------------
set -euo pipefail

OUT="${1:?Uso: $0 <archivo-de-salida.json>}"
: "${SMTP_USERNAME:?Falta SMTP_USERNAME}"
: "${ALERT_EMAIL_TO:?Falta ALERT_EMAIL_TO}"

EMAIL_RE='^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'

if [[ ! "$SMTP_USERNAME" =~ $EMAIL_RE ]]; then
  echo "::error title=SMTP_USERNAME inválido::SMTP_USERNAME debe ser una dirección de correo (la cuenta de Gmail que envía)." >&2
  exit 1
fi

# Destinatarios: sin espacios, separados por coma, cada uno con formato de correo.
TO="${ALERT_EMAIL_TO// /}"
IFS=',' read -r -a destinatarios <<< "$TO"
if [ "${#destinatarios[@]}" -eq 0 ]; then
  echo "::error title=ALERT_EMAIL_TO vacío::ALERT_EMAIL_TO no tiene ninguna dirección." >&2
  exit 1
fi
for d in "${destinatarios[@]}"; do
  if [[ ! "$d" =~ $EMAIL_RE ]]; then
    echo "::error title=ALERT_EMAIL_TO inválido::ALERT_EMAIL_TO debe ser una o más direcciones de correo separadas por coma." >&2
    exit 1
  fi
done

umask 077
cat > "$OUT" <<EOF
{
  "alertmanager": {
    "config": {
      "global": {
        "smtp_auth_username": "${SMTP_USERNAME}"
      }
    },
    "templateFiles": {
      "charmeetchic-correo-direcciones.tmpl": "{{ define \"charmeetchic.email.from\" }}${SMTP_USERNAME}{{ end }}\n{{ define \"charmeetchic.email.to\" }}${TO}{{ end }}\n"
    }
  }
}
EOF
echo "Values temporal del correo de Alertmanager generado ($(wc -c < "$OUT") bytes; no se muestra su contenido)."
