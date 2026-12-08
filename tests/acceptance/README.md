# Pruebas de aceptación (Newman)

Suite que el job `deploy` del CI ejecuta contra la API **ya desplegada** en kind, después del smoke test. Es el gate de
producción: si falla una sola aserción, `deploy` termina en rojo y `deploy-aks` (que tiene `needs: deploy`) no despliega
en AKS.

Solo usa endpoints que **no requieren un token de Firebase**, así corre igual en staging (JWT local) y en production
(Firebase). La colección de la demo (`postman/charmeetchic-demo.postman_collection.json`) no se modifica: necesita un
token real y servicios (RabbitMQ, Kafka) que no existen en el clúster del CI.

| Carpeta de la colección | Qué comprueba |
|---|---|
| 1. Disponibilidad | `GET /api/health` → 200, `status: UP` y la versión del `pom.xml` |
| 2. Catálogo público | `/api/products` → 200 con productos válidos; detalle por id; búsqueda por texto; filtros `minPrice`/`maxPrice` (todos los precios dentro del rango); filtros combinados; `/api/categories` |
| 3. Errores de cliente | 404 en producto y categoría inexistentes; 400 en id no numérico, `minPrice > maxPrice` y precio no numérico |
| 4. Seguridad sin token | 401 con `WWW-Authenticate: Bearer` en `/api/profile`, `/api/orders`, `/api/products/low-stock`, `POST` y `DELETE` de productos, reportes, y con un token inválido |
| 5. Actuator | 401 en `/api/actuator/env`; `/api/actuator/health` sin detalles internos |

## Archivos

| Archivo | Uso |
|---|---|
| `charmeetchic-acceptance.postman_collection.json` | La suite (Postman Collection v2.1). Variables: `baseUrl` y `expectedVersion` |
| `package.json` + `package-lock.json` | Newman **6.2.3** fijo; `npm ci` instala exactamente el árbol del lock (integridad sha512) |
| `run-acceptance.sh` | Instala Newman si falta y ejecuta la suite; deja `reports/acceptance-junit.xml` y `reports/acceptance.json` |
| `summary.js` | Convierte el JSON de Newman en la tabla del Job Summary |

`reports/` y `node_modules/` no se versionan.

## Ejecutarla en local

```bash
docker build -t charmeetchic-api:local .
docker run -d --name cc-api -p 8080:8080 charmeetchic-api:local
tests/acceptance/run-acceptance.sh http://localhost:8080            # versión esperada: la del pom.xml
node tests/acceptance/summary.js tests/acceptance/reports/acceptance.json
docker rm -f cc-api
```

Contra kind: `kubectl -n charmeetchic port-forward svc/charmeetchic-api 18080:80` y
`tests/acceptance/run-acceptance.sh http://localhost:18080`.

En local sin RabbitMQ, `/api/actuator/health` responde 503 (el indicador de RabbitMQ da DOWN); la prueba lo acepta
porque solo verifica que no se expongan detalles. En Kubernetes la mensajería está apagada y responde 200.
