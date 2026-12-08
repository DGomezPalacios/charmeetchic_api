#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# DEMO: foto del estado de las alertas y de la API en AKS.
#
#   scripts/demo/estado-alertas.sh            # una vez
#   scripts/demo/estado-alertas.sh --seguir   # se repite cada 15 s (Ctrl+C para salir)
#
# Muestra, en orden del camino de una alerta:
#   1. Prometheus: alertas de la API en "pending" (condición cumplida, esperando el for:) o "firing".
#   2. Alertmanager: alertas activas, es decir, las que se notifican por correo (amtool dentro del pod).
#   3. HPA y pods de la API (réplicas, CPU y estado).
# -----------------------------------------------------------------------------
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/demo/comun.sh
source "$DIR/comun.sh"

mostrar() {
  echo "================ $(date '+%Y-%m-%d %H:%M:%S') ================"
  echo "== 1. Prometheus: alertas de ${NS_APP} (pending -> firing)"
  printf '  %-8s %-36s %-9s %-40s %s\n' ESTADO ALERTA SEVERIDAD POD ""
  alertas_prometheus
  echo
  echo "== 2. Alertmanager: alertas activas (las que se envían por correo)"
  amtool_en_pod alert query "namespace=${NS_APP}" || echo "  (no se pudo consultar Alertmanager)"
  echo
  echo "== 3. HPA y pods de la API"
  kubectl -n "$NS_APP" get hpa "$DEPLOY_API" || true
  kubectl -n "$NS_APP" get pods -l app.kubernetes.io/name="$DEPLOY_API" -o wide || true
  kubectl -n "$NS_APP" top pods -l app.kubernetes.io/name="$DEPLOY_API" 2>/dev/null || true
}

case "${1:-}" in
  ""|--seguir) ;;
  *) echo "Uso: $0 [--seguir]" >&2; exit 2 ;;
esac

verificar_cluster

case "${1:-}" in
  --seguir)
    while true; do
      mostrar
      echo
      sleep 15
    done
    ;;
  "")
    mostrar
    ;;
  *)
    echo "Uso: $0 [--seguir]" >&2
    exit 2
    ;;
esac
