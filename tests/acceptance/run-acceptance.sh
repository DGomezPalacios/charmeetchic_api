#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# Ejecuta la suite de aceptación (Newman) contra una API ya levantada.
#
#   tests/acceptance/run-acceptance.sh [BASE_URL] [EXPECTED_VERSION]
#     BASE_URL          por defecto http://localhost:8080 (sin /api al final)
#     EXPECTED_VERSION  versión que debe informar /api/health; por defecto la del pom.xml
#
# Newman se instala con `npm ci` desde package-lock.json: versión exacta (6.2.3) y todo el árbol de
# dependencias fijado por integridad (sha512), sin scripts de instalación (--ignore-scripts).
# Reportes en tests/acceptance/reports/: acceptance-junit.xml (JUnit) y acceptance.json (detalle por request).
# Código de salida distinto de 0 si falla cualquier aserción (lo usa el job deploy como gate de producción).
# -----------------------------------------------------------------------------
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
BASE_URL="${1:-${BASE_URL:-http://localhost:8080}}"
EXPECTED_VERSION="${2:-${EXPECTED_VERSION:-}}"
if [ -z "$EXPECTED_VERSION" ]; then
  # Primer <version> después de </parent>: la versión del proyecto, no la de Spring Boot.
  EXPECTED_VERSION="$(sed -n '/<\/parent>/,$p' "$ROOT/pom.xml" | grep -m1 -o '<version>[^<]*</version>' | sed 's/<[^>]*>//g')"
fi

cd "$DIR"
if [ ! -x node_modules/.bin/newman ]; then
  npm ci --ignore-scripts --no-audit --no-fund
fi
mkdir -p reports

echo "Suite de aceptación contra ${BASE_URL} (versión esperada ${EXPECTED_VERSION})"
node_modules/.bin/newman run charmeetchic-acceptance.postman_collection.json \
  --env-var "baseUrl=${BASE_URL}" \
  --env-var "expectedVersion=${EXPECTED_VERSION}" \
  --timeout-request 15000 \
  --color off \
  --reporters cli,junit,json \
  --reporter-junit-export reports/acceptance-junit.xml \
  --reporter-json-export reports/acceptance.json
