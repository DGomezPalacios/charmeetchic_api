#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# DEMO: simula la caída de la API en AKS para disparar las alertas critical y recibir los correos.
#
#   scripts/demo/simular-caida.sh               # escala la API a 0 y espera a que la alerta esté firing
#   scripts/demo/simular-caida.sh --restaurar   # vuelve a 2 réplicas -> correo [RESOLVED]
#
# Al escalar a 0 no quedan pods ni targets: CharmeetchicApiSinReplicas (0 réplicas disponibles o ningún target UP)
# pasa a firing en ~1,5-2 min (for: 1m + evaluación cada 30 s) y Alertmanager envía el correo [FIRING] tras
# group_wait (30 s): ~2-3 min en total. CharmeetchicApiTargetDown se dispara cuando un pod EXISTE pero no responde
# (up == 0); con 0 pods no hay target, así que en esta simulación lo normal es ver solo SinReplicas.
# Con --restaurar, la alerta se resuelve cuando los pods quedan Ready (~1-2 min) y el correo [RESOLVED] llega en el
# siguiente group_interval (hasta 2 min después): ~3-4 min en total.
#
# Mientras la API está en 0, el HPA no escala (Kubernetes desactiva el autoscaling con 0 réplicas); vuelve a
# funcionar al restaurar.
# -----------------------------------------------------------------------------
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/demo/comun.sh
source "$DIR/comun.sh"

ALERTA="CharmeetchicApiSinReplicas"
REPLICAS_NORMALES=2
ESPERA_MAX_SEGUNDOS=420

case "${1:-}" in
  ""|--restaurar) ;;
  *) echo "Uso: $0 [--restaurar]" >&2; exit 2 ;;
esac

verificar_cluster

case "${1:-}" in
  --restaurar)
    echo "==> Restaurando ${DEPLOY_API} a ${REPLICAS_NORMALES} réplicas"
    kubectl -n "$NS_APP" scale "deployment/${DEPLOY_API}" --replicas="$REPLICAS_NORMALES"
    kubectl -n "$NS_APP" rollout status "deployment/${DEPLOY_API}" --timeout=600s
    kubectl -n "$NS_APP" get pods -l app.kubernetes.io/name="$DEPLOY_API" -o wide
    echo
    echo "==> Esperando a que ${ALERTA} se resuelva en Alertmanager (máximo ${ESPERA_MAX_SEGUNDOS} s)"
    inicio=$(date +%s)
    while alerta_activa_en_alertmanager "$ALERTA"; do
      if [ $(( $(date +%s) - inicio )) -ge "$ESPERA_MAX_SEGUNDOS" ]; then
        echo "AVISO: la alerta sigue activa; revisa con scripts/demo/estado-alertas.sh" >&2
        exit 1
      fi
      printf '  %3d s: todavía activa\n' "$(( $(date +%s) - inicio ))"
      sleep 15
    done
    echo "==> ${ALERTA} resuelta: el correo [RESOLVED] llega en hasta 2 minutos (group_interval)."
    ;;
  "")
    echo "==> Estado actual"
    kubectl -n "$NS_APP" get deployment "$DEPLOY_API"
    echo
    echo "==> Escalando ${DEPLOY_API} a 0 réplicas (la API queda CAÍDA)"
    kubectl -n "$NS_APP" scale "deployment/${DEPLOY_API}" --replicas=0
    kubectl -n "$NS_APP" wait --for=delete pod -l app.kubernetes.io/name="$DEPLOY_API" --timeout=120s || true
    echo
    echo "==> Esperando a que ${ALERTA} esté firing en Alertmanager (máximo ${ESPERA_MAX_SEGUNDOS} s)"
    inicio=$(date +%s)
    until alerta_activa_en_alertmanager "$ALERTA"; do
      if [ $(( $(date +%s) - inicio )) -ge "$ESPERA_MAX_SEGUNDOS" ]; then
        echo "AVISO: la alerta no llegó a Alertmanager; revisa con scripts/demo/estado-alertas.sh" >&2
        exit 1
      fi
      printf '  %3d s: en Prometheus:\n' "$(( $(date +%s) - inicio ))"
      alertas_prometheus
      sleep 15
    done
    echo
    echo "==> ${ALERTA} está FIRING en Alertmanager:"
    amtool_en_pod alert query "alertname=${ALERTA}"
    echo
    echo "El correo [FIRING] sale tras group_wait (30 s). Para recuperar la API y recibir el [RESOLVED]:"
    echo "  scripts/demo/simular-caida.sh --restaurar"
    ;;
  *)
    echo "Uso: $0 [--restaurar]" >&2
    exit 2
    ;;
esac
