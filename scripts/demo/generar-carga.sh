#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# DEMO: carga sobre la API en AKS para que el HPA escale y se dispare la alerta CharmeetchicPodCpuAlta (correo).
#
#   scripts/demo/generar-carga.sh [minutos] [concurrencia]      (por defecto: 6 minutos, 20 en paralelo)
#
# Qué pasa (tiempos aproximados desde que empieza la carga):
#   ~0:30  la CPU de los pods pasa el 70 % del request -> el HPA sube réplicas (máximo 3 en el overlay aks).
#   ~1:00  CharmeetchicPodCpuAlta queda "pending" en Prometheus (CPU > 80 % del request).
#   ~3:00  pasa a "firing" (for: 2m) -> Alertmanager espera group_wait (30 s) -> correo [FIRING].
#   fin    la carga termina; la CPU baja en ~2 min y llega el correo [RESOLVED] (hasta group_interval 2 m después).
#
# Aplica el Job versionado k8s/demo/generador-carga-job.yaml (imagen fijada por digest, Pod Security restricted),
# muestra sus logs mientras corre y lo borra al terminar o si se interrumpe con Ctrl+C.
# -----------------------------------------------------------------------------
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
# shellcheck source=scripts/demo/comun.sh
source "$DIR/comun.sh"

MINUTOS="${1:-6}"
CONCURRENCIA="${2:-20}"
JOB="generador-carga"

if ! [[ "$MINUTOS" =~ ^[0-9]+$ ]] || [ "$MINUTOS" -lt 1 ] || [ "$MINUTOS" -gt 30 ]; then
  echo "ERROR: los minutos deben ser un entero entre 1 y 30 (recibido: ${MINUTOS})." >&2
  exit 2
fi
if ! [[ "$CONCURRENCIA" =~ ^[0-9]+$ ]] || [ "$CONCURRENCIA" -lt 1 ] || [ "$CONCURRENCIA" -gt 100 ]; then
  echo "ERROR: la concurrencia debe ser un entero entre 1 y 100 (recibido: ${CONCURRENCIA})." >&2
  exit 2
fi

verificar_cluster

limpiar() {
  echo
  echo "==> Borrando el Job ${JOB}"
  kubectl -n "$NS_APP" delete job "$JOB" --ignore-not-found --wait=false >/dev/null || true
}
trap limpiar EXIT

echo "==> Estado inicial"
kubectl -n "$NS_APP" get hpa "$DEPLOY_API" || true
kubectl -n "$NS_APP" get pods -l app.kubernetes.io/name="$DEPLOY_API" -o wide || true

# Un Job anterior (de una demo cortada) impediría crear el nuevo: se borra primero.
kubectl -n "$NS_APP" delete job "$JOB" --ignore-not-found --wait=true >/dev/null

echo
echo "==> Lanzando ${JOB}: ${MINUTOS} minutos, ${CONCURRENCIA} requests en paralelo"
sed -e "s/__DURACION_SEGUNDOS__/$((MINUTOS * 60))/" -e "s/__CONCURRENCIA__/${CONCURRENCIA}/" \
  "$ROOT/k8s/demo/generador-carga-job.yaml" | kubectl apply -f -

cat <<EOF

Mientras corre, en OTRAS terminales:
  kubectl -n ${NS_APP} get hpa ${DEPLOY_API} -w            # réplicas y % de CPU del HPA
  kubectl -n ${NS_APP} top pods                             # CPU real de cada pod
  scripts/demo/estado-alertas.sh                            # pending/firing en Prometheus y Alertmanager
  Grafana -> dashboard "Charme et Chic - API y pipeline" -> paneles "CPU de la API: % del request" y "HPA"
Correo esperado: [FIRING] CharmeetchicPodCpuAlta ~3 min después de empezar; [RESOLVED] ~2-4 min después de terminar.

EOF

kubectl -n "$NS_APP" wait --for=condition=Ready pod -l job-name="$JOB" --timeout=180s >/dev/null
echo "==> Logs del generador (Ctrl+C corta la carga y borra el Job)"
kubectl -n "$NS_APP" logs -f "job/${JOB}"

if kubectl -n "$NS_APP" wait --for=condition=complete "job/${JOB}" --timeout=60s >/dev/null 2>&1; then
  echo "==> Carga completada."
else
  echo "AVISO: el Job no terminó como 'complete'; revisa: kubectl -n ${NS_APP} describe job ${JOB}" >&2
fi

echo
echo "==> Estado al terminar la carga"
kubectl -n "$NS_APP" get hpa "$DEPLOY_API" || true
alertas_prometheus
echo
echo "La CPU baja en ~2 minutos; el HPA vuelve a 2 réplicas en ~5 minutos (ventana de estabilización)."
echo "Sigue el correo [RESOLVED] con: scripts/demo/estado-alertas.sh"
