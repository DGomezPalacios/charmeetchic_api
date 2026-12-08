#!/usr/bin/env bash
# Las constantes se usan en los scripts que hacen source de este archivo, no aquí.
# shellcheck disable=SC2034
# -----------------------------------------------------------------------------
# Funciones comunes de los scripts de demo de alertas (scripts/demo/*.sh). Se carga con `source`; no se ejecuta
# sola. Funciona en Linux, macOS y Git Bash de Windows, con kubectl apuntando al clúster AKS. No necesita jq ni
# port-forward:
#   - Prometheus se consulta por el proxy del API server (kubectl get --raw), autenticado con el kubeconfig;
#   - Alertmanager se consulta con el amtool que trae su propia imagen (kubectl exec).
# -----------------------------------------------------------------------------

# Git Bash convierte argumentos que empiezan con "/" en rutas de Windows; kubectl los necesita tal cual.
export MSYS_NO_PATHCONV=1

# Constantes que usan los scripts que cargan este archivo.
NS_APP="charmeetchic"
NS_MON="monitoring"
DEPLOY_API="charmeetchic-api"
PROM_PROXY="/api/v1/namespaces/${NS_MON}/services/kps-prometheus:9090/proxy"

# Falla con un mensaje claro si kubectl no está o no llega al clúster.
verificar_cluster() {
  if ! command -v kubectl >/dev/null 2>&1; then
    echo "ERROR: kubectl no está instalado o no está en el PATH." >&2
    exit 1
  fi
  if ! kubectl get namespace "$NS_APP" >/dev/null 2>&1; then
    echo "ERROR: kubectl no llega al namespace ${NS_APP} (contexto actual: $(kubectl config current-context 2>/dev/null || echo ninguno))." >&2
    echo "       Obtén las credenciales de AKS: az aks get-credentials --resource-group <rg> --name <aks>" >&2
    exit 1
  fi
}

# Nombre del pod de Alertmanager (StatefulSet de kube-prometheus-stack).
pod_alertmanager() {
  kubectl -n "$NS_MON" get pods -l app.kubernetes.io/name=alertmanager -o jsonpath='{.items[0].metadata.name}'
}

# amtool dentro del pod de Alertmanager. Uso: amtool_en_pod alert query [filtros...]
amtool_en_pod() {
  kubectl -n "$NS_MON" exec "$(pod_alertmanager)" -c alertmanager -- \
    amtool --alertmanager.url=http://localhost:9093 "$@"
}

# Valor de un campo "clave":"valor" en un fragmento de JSON (sin jq).
campo_json() {
  printf '%s' "$2" | grep -o "\"$1\":\"[^\"]*\"" | head -1 | cut -d'"' -f4
}

# Alertas de Prometheus de la API (namespace charmeetchic) en estado pending o firing, una por línea:
#   <estado> <alertname> <severidad> <pod> desde <activeAt>
alertas_prometheus() {
  local json
  json=$(kubectl get --raw "${PROM_PROXY}/api/v1/alerts" 2>/dev/null) || {
    echo "  (no se pudo consultar Prometheus)"
    return 0
  }
  printf '%s
' "$json" | sed 's/{"labels":/\n{"labels":/g' | tail -n +2 | while IFS= read -r alerta; do
    [ "$(campo_json namespace "$alerta")" = "$NS_APP" ] || continue
    printf '  %-8s %-36s %-9s %-40s desde %s\n' \
      "$(campo_json state "$alerta")" "$(campo_json alertname "$alerta")" \
      "$(campo_json severity "$alerta")" "$(campo_json pod "$alerta" | grep . || echo -)" "$(campo_json activeAt "$alerta")"
  done
}

# 0 si Alertmanager tiene la alerta activa (es decir, firing y en camino al correo).
alerta_activa_en_alertmanager() {
  local nombre="$1"
  # Sin alertas, amtool imprime solo el encabezado: se busca el nombre en las filas.
  amtool_en_pod alert query "alertname=${nombre}" 2>/dev/null | grep -q "^${nombre}"
}
