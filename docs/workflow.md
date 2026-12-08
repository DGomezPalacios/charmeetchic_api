# Flujo de trabajo y pipeline de CI/CD

Diagramas del modelo de ramas GitFlow y del pipeline de integración y entrega continua (CI/CD) de **charmeetchic-api**. Las reglas
completas están en [CONTRIBUTING.md](../CONTRIBUTING.md). Volver al [README](../README.md).

---

## Flujo de ramas (GitFlow)

```mermaid
gitGraph
    commit id: "estado inicial"
    commit id: "ci: workflow + plantilla PR"
    branch develop
    checkout develop
    branch feature/health-version
    checkout feature/health-version
    commit id: "feat(health)"
    commit id: "test(health)"
    commit id: "docs(readme) health"
    checkout develop
    merge feature/health-version id: "PR #1"
    branch feature/filtro-precio
    checkout feature/filtro-precio
    commit id: "feat(products)"
    commit id: "test(products)"
    commit id: "docs(readme) filtro"
    commit id: "fix(products) negativos"
    checkout develop
    merge feature/filtro-precio id: "PR #2"
    checkout main
    merge develop id: "PR #3 release" tag: "v1.0.0"
    checkout develop
    branch docs/guia-devops
    checkout docs/guia-devops
    commit id: "docs(contributing)"
    commit id: "docs(workflow)"
    commit id: "docs(readme) devops"
    checkout develop
    merge docs/guia-devops id: "PR docs"
    checkout main
    branch hotfix/firebase-project-id
    checkout hotfix/firebase-project-id
    commit id: "docs(readme): corrige Project ID de Firebase por defecto en el README"
    checkout main
    merge hotfix/firebase-project-id id: "PR hotfix" tag: "v1.0.1"
    checkout develop
    merge main id: "back-merge"
    checkout main
    merge develop id: "PR release v1.1.0" tag: "v1.1.0"
```

Secuencia real de versiones:

1. **Release `v1.0.0`**: el PR #3 lleva `develop` (PR #1 y PR #2) a `main`; el commit de merge se marca con el tag
   anotado `v1.0.0`.
2. **Documentación a `develop`**: `docs/guia-devops` (esta guía, `CONTRIBUTING.md` y la sección DevOps del README)
   se integra en `develop` mediante PR. Todavía no llega a `main`.
3. **Hotfix `v1.0.1`**: `hotfix/*` es una corrección urgente sobre `main` (producción). En este proyecto corrige
   documentación: el Project ID de Firebase por defecto indicado en el README de producción. Sale de `main`, vuelve
   a `main` con el tag `v1.0.1` y se hace back-merge de `main` a `develop` para no perder la corrección.
4. **Release `v1.1.0`**: un nuevo PR `develop → main` lleva la documentación y las convenciones a producción, junto
   con la corrección del hotfix ya incorporada en `develop`.

---

## Pipeline de CI/CD

El workflow [`ci.yml`](../.github/workflows/ci.yml) valida en `gitflow-guard`, `build-and-test`, `sonarcloud`,
`docker-build`, `k8s-validate` y `compliance-audit` (corren también en los PRs) y entrega en `publish-image`, `deploy`
(kind) y `deploy-aks` (AKS), que solo corren en push, después de que la validación terminó en verde. Los jobs
`rabbit-admin`, `gateway` y `kafka-admin` compilan y prueban los microservicios en paralelo.

Tres compuertas (gates) encadenadas protegen producción (Evaluación Final Transversal):

1. **Pruebas unitarias dentro de un contenedor**: `docker-build` construye la etapa `test` del `Dockerfile`
   (`docker build --target test`) antes que la imagen final. Si una prueba falla, el job falla y no se publica nada.
2. **Publicación en tres registros con el mismo digest**: `publish-image` construye una sola vez en GHCR y copia ese
   índice OCI a **Docker Hub** y **Azure Container Registry** sin reconstruir (mismos tags y mismo `sha256`).
3. **Pruebas de aceptación antes de producción**: `deploy` corre la suite de Newman (`tests/acceptance/`) contra la API
   desplegada en kind, y `deploy-aks` depende de `deploy`: AKS solo se actualiza si la suite pasó.

```mermaid
flowchart TD
    EV["Evento de Git"] --> EVPR["pull_request<br/>hacia develop o main"]
    EV --> EVD["push a develop"]
    EV --> EVM["push a main<br/>(merge de release o hotfix)"]
    EV --> EVT["push de tag vX.Y.Z"]

    EVPR & EVD & EVM & EVT --> BT

    subgraph VALIDACION["Validación (PR y push)"]
        BT["build-and-test<br/>mvn test · mvn verify (integración + JaCoCo)<br/>smoke test del JAR · Job Summary · artefactos"]
        BT --> SC["sonarcloud<br/>análisis + quality gate<br/>(no corre en tags)"]
        BT --> DB["docker-build<br/>pruebas unitarias EN CONTENEDOR (docker build --target test)<br/>metadata-action (labels OCI) · build de la imagen final<br/>Trivy SARIF/tabla · contenedor healthy · gate CRITICAL"]
        BT --> KV["k8s-validate<br/>kustomize build dev, prod, aks y observability<br/>kubeconform -strict (K8s 1.35.8 + CRDs)"]
        BT --> CA["compliance-audit<br/>conftest verify · políticas OPA/Rego<br/>(manifiestos, charts, workflow, repo)<br/>reporte Job Summary + JSON"]
    end

    subgraph ENTREGA["Entrega (solo push)"]
        PI["publish-image<br/>GHCR · build: tags sha-commit y rama · tag vX.Y.Z: promoción sin rebuild<br/>copia del MISMO digest a Docker Hub y ACR (mismos tags)<br/>labels OCI · SBOM · provenance · atestación<br/>outputs: digest + tag sha"]
        DE["deploy<br/>kind en el runner · imagen de GHCR por digest<br/>Secrets generados · kustomize (imagen + trazabilidad)<br/>apply -k · rollout status · smoke test en el clúster<br/>PRUEBAS DE ACEPTACIÓN (Newman) · reporte JUnit"]
    end

    BT & DB --> PI
    PI & KV --> DE
    PI & DE & CA & KV & SC --> DA["deploy-aks (solo main, solo si la aceptación pasó)<br/>imagen de ACR por digest (--attach-acr)<br/>helm upgrade --install monitoreo · overlay aks<br/>rollout · smoke test · target UP en Prometheus<br/>métricas al Pushgateway (port-forward)"]

    DE -->|"develop"| STG["Environment staging<br/>overlay dev"]
    DE -->|"main"| PRD["Environment production<br/>overlay prod (kind)"]
    DA --> AKS["Environment production<br/>AKS · overlay aks"]
    STG & PRD & AKS --> GD["GitHub Deployments<br/>(historial por entorno)"]

    SC & DB & KV & CA --> CK{"¿Checks requeridos OK<br/>y conversaciones resueltas?"}
    CK -->|"sí (PR)"| MG["Merge permitido"]
    CK -->|no| BL["Merge bloqueado"]
```

### Cuándo corre cada job

| Job | `pull_request` | push a `develop` | push a `main` | push de tag `vX.Y.Z` |
|---|:---:|:---:|:---:|:---:|
| `build-and-test` | ✅ | ✅ | ✅ | ✅ |
| `sonarcloud` | ✅ (no desde forks) | ✅ | ✅ | — |
| `docker-build` | ✅ | ✅ | ✅ | ✅ |
| `k8s-validate` | ✅ | ✅ | ✅ | ✅ |
| `publish-image` | — | ✅ GHCR + Docker Hub + ACR: `sha-…`, `develop` | ✅ GHCR + Docker Hub + ACR: `sha-…`, `main` | ✅ sin rebuild en los tres: `X.Y.Z`, `X.Y` al digest de `sha-…` |
| `compliance-audit` | ✅ | ✅ | ✅ | ✅ |
| `deploy` (+ aceptación) | — | ✅ **staging** (overlay dev) | ✅ **production** (overlay prod) | — |
| `deploy-aks` | — | — | ✅ **production** en AKS (overlay aks), si `deploy` pasó | — |
| `rabbit-admin`, `gateway`, `kafka-admin` | ✅ | ✅ | ✅ | ✅ |

- Un **tag** no despliega ni reconstruye: el commit etiquetado ya se desplegó en production cuando llegó a `main`; el
  tag solo agrega los nombres de versión `X.Y.Z` y `X.Y` al digest ya publicado de `sha-<commit>` (promoción), en
  GHCR, Docker Hub y ACR.
- **Gate de aceptación**: `deploy-aks` tiene `needs: deploy`. Si la suite de Newman falla en kind (o el smoke test, o
  el rollout), el job `deploy` termina en rojo y GitHub omite `deploy-aks`: la versión no llega a AKS.
- **`compliance-audit` es check requerido** en `main` y `develop`; **`deploy-aks` no** (solo corre en el push a
  `main`). `deploy` y `deploy-aks` usan el mismo environment `production`: si tiene *Required reviewers*, cada uno
  espera su aprobación.
- **`publish-image` y `deploy` NO son checks requeridos** de la protección de ramas: no corren en los PRs (un PR no
  debe publicar artefactos ni desplegar, y un PR desde un fork no tendría permiso para escribir en el registro). Si
  se marcaran como requeridos, ningún PR podría mergearse, porque el check nunca aparecería. Corren después del merge,
  en el push a `develop` o `main`, y un fallo queda visible en la pestaña *Actions*, en el badge del README y en el
  historial del entorno.
- **Concurrencia**: en un PR, un commit nuevo cancela la ejecución anterior. En un push no se cancela: cortar a la
  mitad una publicación o un despliegue dejaría el entorno en un estado intermedio; la ejecución nueva espera.

---

## Cadena de trazabilidad

Desde cualquier punto se puede llegar al commit, y desde el commit a todo lo demás:

```mermaid
flowchart LR
    C["Commit<br/>SHA completo"] --> I["Imagen en GHCR, Docker Hub y ACR<br/>tag inmutable sha-commit<br/>+ el MISMO digest sha256"]
    I --> L["Labels y anotaciones OCI<br/>revision = commit · source = repo<br/>version · created"]
    I --> S["SBOM + provenance (BuildKit)<br/>atestación GitHub (Sigstore)"]
    I --> D["Despliegue en Kubernetes<br/>imagen sha-commit"]
    D --> A["Anotaciones del pod<br/>git-commit · image-digest · workflow-run<br/>label app.kubernetes.io/version"]
    D --> R["kubectl rollout history<br/>CHANGE-CAUSE: Despliegue entorno del commit sha (run N)"]
    D --> G["GitHub Deployments<br/>staging / production → ejecución del workflow"]
```

| Eslabón | Dónde se ve | Cómo |
|---|---|---|
| Commit → imagen | Job Summary de `publish-image`; GHCR, Docker Hub y ACR | Tag `sha-<7 caracteres>` (no se reutiliza) y digest, idéntico en los tres registros. `docker pull ghcr.io/dgomezpalacios/charmeetchic-api@<digest>` (o `docker.io/<usuario>/charmeetchic-api@<digest>`, `<acr>.azurecr.io/charmeetchic-api@<digest>`) |
| Imagen → commit | Labels OCI de la imagen | `docker inspect --format '{{json .Config.Labels}}' <imagen>`: `org.opencontainers.image.revision` es el commit y `version` sale de metadata-action (la rama o `pr-N`), no está escrita a mano. Una imagen promovida a `X.Y.Z` conserva la label del build original: cambiarla cambiaría el digest; la versión publicada son sus tags. |
| Contenido y origen de la imagen | SBOM y provenance en el registro; atestación en el repositorio | `docker buildx imagetools inspect <imagen> --format '{{json .SBOM}}'` · `gh attestation verify oci://<imagen>@<digest> --repo DGomezPalacios/charmeetchic_api` |
| Despliegue → commit e imagen | Pods del clúster | Anotaciones `charmeetchic.cl/git-commit` (SHA completo), `charmeetchic.cl/image-digest`, `charmeetchic.cl/workflow-run` y la label `app.kubernetes.io/version`. |
| Historial de despliegues | `kubectl rollout history` | Columna CHANGE-CAUSE: `Despliegue <entorno> del commit <sha> (run <número>)`. |
| Historial por entorno | Pestaña *Deployments* del repositorio | Cada ejecución de `deploy` crea un deployment en `staging` o `production`, con el commit y el enlace a la ejecución (Job Summary con pods, rollout history y smoke test). |

> El clúster de `deploy` es un entorno **cloud simulado**: un kind efímero creado en el runner, que desaparece al
> terminar el job. Lo que persiste es la trazabilidad: la imagen en GHCR, la atestación, el Job Summary y el historial
> de GitHub Deployments. Detalle en [kubernetes.md](kubernetes.md#despliegue-automático).

---

## Cuándo se ejecuta el workflow

| Evento | Rama / tag | ¿Se ejecuta? | Efecto |
|---|---|---|---|
| `pull_request` | hacia `develop` | Sí | Validación: `build-and-test`, `sonarcloud`, `docker-build`, `k8s-validate`. Checks requeridos para mergear. |
| `pull_request` | hacia `main` | Sí | Valida la release o el hotfix antes de llegar a producción; mismos checks. |
| `push` | `develop` | Sí | Validación + publicación de la imagen en GHCR, Docker Hub y ACR (`sha-…`, `develop`) + despliegue en **staging** + pruebas de aceptación. Resultado en el badge del README. |
| `push` | `main` | Sí | Validación + publicación en los tres registros (`sha-…`, `main`) + despliegue en **production** (kind) + pruebas de aceptación + despliegue en **AKS** (solo si la aceptación pasó). |
| `push` | tag `vX.Y.Z` | Sí | Validación + promoción: los tags `X.Y.Z` y `X.Y` se agregan al digest ya publicado de `sha-<commit>` en los tres registros, sin rebuild. Sin despliegue ni SonarCloud. |
| `push` | `feature/*`, `docs/*`, `hotfix/*` | No | No hay ejecución hasta que se abre el PR. |

---

## Steps de `.github/workflows/ci.yml`

Todos los jobs corren en `ubuntu-latest`. Configuración común:

- **`permissions: contents: read`** a nivel global: el `GITHUB_TOKEN` solo puede leer el código. Cada job que
  necesita más lo pide en su propio bloque: `docker-build` (`security-events: write`, para el SARIF de Trivy),
  `publish-image` (`packages: write`, `id-token: write`, `attestations: write`) y `deploy` (`packages: read`).
- **`concurrency`** por PR (o por rama/tag en los push); `cancel-in-progress` solo en los PRs.
- **`timeout-minutes`** en cada job (20; 10 en `k8s-validate`; 15 en `compliance-audit`; 30 en `deploy`; 45 en
  `deploy-aks`), para cortar un job colgado.
- Las actions de terceros (`docker/*`, `aquasecurity/*`) están fijadas por el SHA completo del commit, con la versión
  en un comentario; Dependabot las actualiza. Las oficiales de GitHub (`actions/*`, `github/*`) usan tag de versión.
  Las herramientas que se descargan (kustomize, kubeconform, kind, kubectl, conftest, helm) tienen versión fija y se verifican con
  su SHA-256 antes de usarse.
- Ningún secreto se escribe en el repositorio: GHCR usa el `GITHUB_TOKEN` del workflow; Docker Hub y ACR, los secrets
  del repositorio `DOCKERHUB_TOKEN` y `ACR_PASSWORD`, que solo llegan al login; y las contraseñas del despliegue se
  generan en el runner. Los **nombres** (`DOCKERHUB_USERNAME`, `ACR_LOGIN_SERVER`, `ACR_USERNAME`) son **variables**
  del repositorio (`vars.*`), no secrets: un nombre de usuario o de registro no es secreto, y si se guarda como secret GitHub enmascara ese texto en todo el
  job y **descarta cualquier output que lo contenga** ("Skip output ... since it may contain secret"). Como el usuario
  de Docker Hub coincide con el dueño del repositorio, el output `image` de `publish-image`
  (`ghcr.io/dgomezpalacios/charmeetchic-api`) llegaba vacío a `deploy` y `docker pull` fallaba con *invalid reference
  format*.

Job `build-and-test`:

1. **Checkout del código** (`actions/checkout@v4`): descarga el repositorio en el runner.
2. **Configurar JDK 17** (`actions/setup-java@v6`): instala Temurin 17 y activa el cache de dependencias Maven para
   acelerar las siguientes ejecuciones.
3. **Pruebas unitarias** (`mvn -B test`): compila y ejecuta solo las pruebas unitarias (surefire).
4. **Pruebas de integración y verificación de cobertura** (`mvn -B verify -DskipUTs=true`): ejecuta las pruebas
   `*IntegrationTest` (failsafe), empaqueta el JAR, genera el reporte de JaCoCo (unitarias + integración) y aplica
   los umbrales de cobertura. No recompila ni repite las unitarias.
5. **Smoke test del JAR**: levanta el JAR generado en segundo plano y consulta `GET /api/health` hasta 30 veces (cada
   2 segundos). Si la aplicación no responde, el job falla; así se verifica que el artefacto realmente arranca.
6. **Publicar resumen de tests y cobertura** (`if: always()`): script bash + awk que escribe en el *Job Summary* los
   tests por tipo y la cobertura de líneas y ramas.
7. **Subir reportes** (`actions/upload-artifact@v7`, `if: always()`): `reportes-tests` (surefire + failsafe) y
   `reporte-cobertura` (HTML de JaCoCo), aunque los pasos anteriores hayan fallado.
8. **Subir JAR generado** (`actions/upload-artifact@v7`): publica el JAR como artefacto `charmeetchic-api-jar`,
   descargable desde la ejecución en la pestaña *Actions*.

Job `sonarcloud` (`needs: build-and-test`; no corre en PRs desde forks, que no reciben secrets, ni en el push de un
tag, cuyo commit ya se analizó al llegar a `main`):

1. **Checkout con `fetch-depth: 0`**: historial completo, que SonarCloud usa para distinguir el código nuevo.
2. **JDK 17 con cache de Maven** y **cache de `~/.sonar/cache`** (`actions/cache@v6`).
3. **`mvn -B verify org.sonarsource.scanner.maven:sonar-maven-plugin:sonar -Dsonar.qualitygate.wait=true`**: corre
   las pruebas, genera el XML de JaCoCo y envía el análisis. La versión del plugin, la organización y el proyecto están
   en el `pom.xml`; el token llega como variable de entorno `SONAR_TOKEN` desde los secrets. El job falla si el
   *quality gate* falla.

Job `docker-build` (`needs: build-and-test`):

0. **Pruebas unitarias en contenedor** (`docker/build-push-action` con `target: test`, equivalente a
   `docker build --target test .`): la etapa `test` del `Dockerfile` parte de la etapa `build` (mismo JDK 17, Maven y
   código) y ejecuta `mvn -B test`. Si una prueba falla, el build falla, el job termina en rojo y `publish-image` no
   corre. No se carga ni publica ninguna imagen de esta etapa; la imagen final no depende de ella (BuildKit no la
   ejecuta al construir sin `--target`), así que no contiene clases de prueba ni JUnit/Mockito. Su cache va en un
   scope propio (`scope=test`) para no pisar el de la imagen final.
1. **Metadatos** (`docker/metadata-action`): genera las labels OCI (`revision`, `source`, `created`, `version`) a
   partir del evento de Git, con las mismas reglas de tags que `publish-image`. `version` es `X.Y.Z` en un tag, el
   nombre de la rama en un push y `pr-<número>` en un PR; ya no hay un `0.0.1-SNAPSHOT` escrito a mano que se
   desactualice al cambiar el `pom.xml`.
2. **Construir imagen** con Buildx (sin publicarla), con las imágenes base fijadas por versión y digest. La app
   (Spring Boot 3.5) se extrae en capas con `jarmode=tools` y arranca con `JarLauncher`.
3. **Trivy: reporte SARIF** (CRITICAL y HIGH, `ignore-unfixed`) y **tabla en el log**; ninguno de los dos falla.
4. **Verificar contenedor**: lo levanta, espera el estado `healthy`, consulta `/api/health` e imprime las labels.
5. **Trivy: gate**: falla el job si hay alguna vulnerabilidad CRITICAL con corrección disponible. Los tres pasos de
   Trivy leen `.trivyignore` (`trivyignores`), donde se documentan los riesgos aceptados con fecha de vencimiento.
6. **Subir SARIF a Code Scanning** (`github/codeql-action/upload-sarif@v4`, `if: always()`): los resultados quedan en
   *Security → Code scanning* aunque el gate haya fallado.

Job `k8s-validate` (`needs: build-and-test`): valida los manifiestos de Kubernetes de `k8s/` sin necesitar un clúster.
Detalle de los manifiestos en [kubernetes.md](kubernetes.md).

1. **Checkout del código** (`actions/checkout@v4`).
2. **Instalar kustomize y kubeconform**: descarga los binarios oficiales de sus releases de GitHub en versiones fijas
   (kustomize `v5.8.3`, kubeconform `v0.8.0`) y verifica cada archivo contra su SHA-256 publicado (`sha256sum -c`)
   antes de usarlo. No usa actions de terceros.
3. **Renderizar overlays** (`kustomize build k8s/overlays/dev` y `.../prod`): falla si un patch no aplica, falta un
   archivo o la base es inválida.
4. **Validar manifiestos** (`kubeconform -strict -summary -kubernetes-version 1.35.8`): valida cada recurso contra el
   esquema oficial de Kubernetes 1.35.8 (la versión del clúster kind). `-strict` rechaza campos inexistentes (por
   ejemplo, una probe mal escrita) que `kubectl apply` ignoraría en silencio. También valida el Secret de ejemplo,
   el pod del smoke test de `deploy` y el Job generador de carga de la demo de alertas (`k8s/demo/`).

Job `publish-image` (`needs: [build-and-test, docker-build]`; solo en push a `develop`, `main` o un tag):

1. **Nombres de las imágenes**: `ghcr.io/<dueño en minúsculas>/charmeetchic-api`,
   `docker.io/<DOCKERHUB_USERNAME>/charmeetchic-api`, `<ACR_LOGIN_SERVER>/charmeetchic-api` y el tag inmutable
   `sha-<7 caracteres>`. Los nombres salen de las variables `DOCKERHUB_USERNAME` y `ACR_LOGIN_SERVER`. Si falta
   alguna de las tres variables o alguno de los dos secrets de Docker Hub y ACR, el job falla antes de publicar en
   ningún registro (o se publica en los tres o en ninguno), con un mensaje que separa las variables de los secrets.
2. **Login en GHCR, Docker Hub y ACR** (`docker/login-action`, fijada por SHA): GHCR con el `GITHUB_TOKEN`
   (`packages: write`); Docker Hub con un *access token* (no la contraseña) y ACR con un token o service principal con
   rol `AcrPush`: usuario y servidor desde las variables, token y contraseña desde los secrets.
3. **Buscar `sha-<commit>` en GHCR** (`docker buildx imagetools inspect`). `sha-<commit>` es inmutable: se
   construye una sola vez. Un error distinto de *not found* detiene el job.
4. **Tag `vX.Y.Z` → promoción sin rebuild**: `docker buildx imagetools create` agrega `X.Y.Z` y `X.Y` (solo `X.Y.Z`
   en una pre-release) al digest de `sha-<commit>` y verifica que cada tag quede en ese digest. Si `sha-<commit>` no
   existe, falla.
5. **Push a una rama con `sha-<commit>` ya publicado** (re-run): no reconstruye; mueve el tag de la rama a ese digest.
6. **Metadatos** (`docker/metadata-action`, solo si hay que construir): tags `sha-<commit>` y nombre de la rama;
   labels y anotaciones OCI (en el manifiesto y en el índice).
7. **Construir y publicar** (`docker/build-push-action`, `push: true`, solo si `sha-<commit>` no existía): reutiliza
   el cache `gha` que llenó `docker-build`, y adjunta la atestación de **provenance** (SLSA, `mode=max`) y el
   **SBOM** generados por BuildKit.
8. **Atestación de procedencia** (`actions/attest-build-provenance`, `id-token: write` y `attestations: write`, solo
   tras un build): atestación firmada con Sigstore, asociada al digest, verificable con `gh attestation verify`.
9. **Replicar en Docker Hub y ACR** (`scripts/ci/replicate-image.sh`): `docker buildx imagetools create` con una sola
   fuente (`ghcr.io/…@sha256:…`) copia el índice OCI tal cual, con su SBOM y provenance, y le pone los mismos tags
   (`sha-<commit>` + rama, o `sha-<commit>` + `X.Y.Z` + `X.Y` en un tag de versión). Comprueba que cada tag de cada
   registro apunte exactamente al digest de GHCR y nunca sobrescribe un `sha-<commit>` que ya exista con otro digest.
10. **Outputs del job**: `image` (GHCR), `sha-tag` y `digest` (el construido o el existente). `deploy` usa la imagen
    de GHCR (y falla con un mensaje claro si `image` o `digest` llegan vacíos); `deploy-aks` usa el mismo digest
    desde ACR, con el nombre del registro tomado de la variable `ACR_LOGIN_SERVER`.
11. **Job Summary**: digest, tag inmutable, modo (construida, reutilizada o promovida), commit, una tabla con la imagen
    por digest en **GHCR, Docker Hub y ACR**, la lista de tags y los comandos para descargar por digest y verificar la
    atestación, con los nombres completos de los tres registros.

Job `deploy` (`needs: [publish-image, k8s-validate]`; solo en push a `develop` o `main`; GitHub Environment `staging`
o `production`). Detalle en [kubernetes.md](kubernetes.md#despliegue-automático).

1. **Instalar kind, kubectl y kustomize** en versiones fijas (kind `v0.33.0`, kubectl `v1.35.8`, kustomize `v5.8.3`),
   verificadas por SHA-256.
2. **Crear el clúster kind** con `k8s/kind-config.yaml` (1 control-plane + 2 workers, Kubernetes 1.35.8).
3. **Descargar la imagen por digest** (`imagen@sha256:…`, el que publicó `publish-image`; `packages: read`),
   etiquetarla **localmente** como `sha-<commit>` y cargarla en los nodos con `kind load docker-image` (kind necesita
   un nombre con tag; los nodos no descargan de GHCR, así que no importa si el paquete es público o privado).
4. **Leer la versión de la aplicación** del `pom.xml` (la que expone `/api/health`).
5. **Crear el namespace y los Secrets** con contraseñas generadas en el runner (`openssl rand`), enmascaradas con
   `::add-mask::` y sin imprimirse.
6. **Fijar imagen y trazabilidad con kustomize** (solo en el runner): `kustomize edit set image` con el tag local
   `sha-<commit>` y un patch del Deployment con `kubernetes.io/change-cause` (incluye el digest), la anotación del
   digest y, en los pods, las del commit completo, el digest y la ejecución, y la label `app.kubernetes.io/version`.
7. **`kubectl apply -k`** del overlay del entorno y **`kubectl rollout status`** con timeout (PostgreSQL 300 s, API
   600 s).
8. **Smoke test dentro del clúster** (`k8s/ci/smoke-test-pod.yaml`): un pod con curl llama al Service;
   `/api/health` debe responder `UP` con la versión desplegada y `/api/products` debe responder 200.
9. **Pruebas de aceptación** (gate de producción): instala Node 22 (`actions/setup-node`) y Newman `6.2.3` con
   `npm ci` desde `tests/acceptance/package-lock.json` (árbol de dependencias fijado por integridad, sin scripts de
   instalación); abre `kubectl port-forward svc/charmeetchic-api 18080:80` y ejecuta
   `tests/acceptance/run-acceptance.sh` contra la API desplegada: `/api/health` UP con la versión del `pom.xml`,
   `/api/products` 200 con datos, búsqueda y filtros de precio, 404, 400, 401 sin token (o con token inválido) en
   endpoints protegidos y 401 en `/api/actuator/env`. Una aserción fallida hace fallar el job y, con él, `deploy-aks`.
10. **Resumen y reporte de aceptación** (`if: always()`): tabla por request en el Job Summary
    (`tests/acceptance/summary.js`) y artefacto `reporte-aceptacion` (JUnit `acceptance-junit.xml` + JSON de Newman).
11. **Diagnóstico** (`if: failure()`): `get pods`, `describe`, eventos y logs de la API (incluido el contenedor
    anterior si se reinició).
12. **Job Summary** (`if: always()`): entorno, commit, imagen y digest, pods con su nodo, anotaciones de trazabilidad,
    `kubectl rollout history` y el resultado del smoke test.

Job `compliance-audit` (`needs: build-and-test`; en PRs y pushes; check requerido). Detalle de las políticas en
[observabilidad.md](observabilidad.md#políticas-de-cumplimiento).

1. **Instalar conftest, kustomize y helm** en versiones fijas (conftest `0.71.1`, kustomize `v5.8.3`, helm `v3.22.1`)
   verificadas por SHA-256.
2. **Tests de las políticas** (`conftest verify`): los `*_test.rego` de `policy/` (41 casos, uno que cumple y uno que
   no por regla). Si una política deja de detectar lo que debe, el job falla aquí.
3. **Auditoría** (`policy/scripts/compliance-audit.sh`): renderiza los overlays `dev`, `prod` y `aks`,
   `k8s/observability`, el pod del smoke test y los charts del monitoreo (`helm template` con nuestros values y las
   versiones de `k8s/observability/versions.env`); genera el input del repositorio (`.trivyignore` y `git ls-files`) y
   evalúa los paquetes `kubernetes`, `workflow` y `repo`. Sale con error ante cualquier incumplimiento.
4. **Job Summary** (`if: always()`): reporte en Markdown con el resultado por objetivo, los incumplimientos con su
   control normativo, las advertencias, las excepciones vigentes y el catálogo de controles.
5. **Artefacto `reporte-cumplimiento`** (`if: always()`): `compliance-report.json` y los manifiestos evaluados.

Job `deploy-aks` (`needs: [build-and-test, publish-image, deploy, compliance-audit, k8s-validate, sonarcloud]`; solo
en push a `main`, y solo si las pruebas de aceptación de `deploy` pasaron; GitHub Environment `production`). Detalle en [observabilidad.md](observabilidad.md#puesta-en-marcha-en-aks).

0. **Verificar los secrets del correo de alertas** (`SMTP_USERNAME`, `SMTP_PASSWORD`, `ALERT_EMAIL_TO` del
   environment `production`): si falta alguno, el job falla antes de tocar el clúster, con el nombre del que falta y
   sin mostrar ningún valor.
1. **Instalar kubectl, kustomize y helm** en versiones fijas, verificadas por SHA-256.
2. **Acceso al clúster**: el secret `KUBE_CONFIG_AKS` (base64 del kubeconfig) se decodifica a un archivo con permisos
   600 en `RUNNER_TEMP`; nunca se imprime. Si falta, el job falla con un mensaje que explica cómo cargarlo.
2b. **Imagen en ACR**: login en ACR (solo en el runner) y `docker buildx imagetools inspect <acr>/charmeetchic-api@<digest>`:
   si ACR no tiene exactamente ese digest, el job falla antes de tocar el clúster (en vez de quedar en
   `ImagePullBackOff`).
3. **Stack de monitoreo** con `helm upgrade --install` (idempotente) de kube-prometheus-stack, Loki, Alloy y
   Pushgateway, y `kubectl apply -k k8s/observability`. El Secret `grafana-admin` se genera en el runner solo si no
   existe. **Correo de Alertmanager**: el Secret `alertmanager-smtp` se crea o actualiza en cada despliegue
   (`kubectl create secret ... --dry-run=client -o yaml | kubectl apply -f -`) y Alertmanager lee la contraseña con
   `smtp_auth_password_file`; el usuario, remitente y destinatario van en un values temporal
   (`scripts/ci/alertmanager-smtp-values.sh`, permisos 600) que se pasa al `helm upgrade` de kube-prometheus-stack y se
   borra al terminar el paso. Ningún dato del correo queda en el repositorio ni en el log. Detalle en
   [observabilidad.md](observabilidad.md#demo-de-alertas-por-correo).
4. **Secret de PostgreSQL** generado en el runner solo si no existe (PostgreSQL fija la contraseña en el primer
   arranque; una nueva en cada despliegue dejaría a la API sin acceso).
5. **Fijar imagen y trazabilidad** en el overlay `aks`: la imagen de **ACR por digest**
   (`<acr>.azurecr.io/charmeetchic-api@sha256:…`; el job falla si el YAML final no la contiene), change-cause, commit,
   digest y ejecución. Sin `imagePullSecrets`: el clúster tiene el ACR adjuntado (`az aks update --attach-acr`) y el
   kubelet descarga con su identidad administrada (rol `AcrPull`).
6. **`kubectl apply -k`**, **rollout status** y **smoke test** dentro del clúster. La duración del despliegue se mide
   desde el apply hasta que pasa el smoke test.
7. **Verificar que Prometheus lee la API**: por port-forward consulta `sum(up{job="charmeetchic-api"})`; falla si
   ningún target está UP en 2 minutos.
8. **Métricas al Pushgateway** (`scripts/ci/push-deploy-metrics.sh`, por port-forward): duración, timestamp,
   cobertura de líneas y ramas y tests (outputs de `build-and-test`), y `charmeetchic_deploy_info{commit, image,
   run_id}`.
9. **Diagnóstico** (`if: failure()`) y **Job Summary** (`if: always()`) con duración, cobertura, tests, targets UP,
   pods, rollout history, smoke test y `helm list`.

Además, `build-and-test` expone como **outputs** `coverage-lines`, `coverage-branches` (desde `jacoco.csv`) y
`tests-total` (suma de los `TEST-*.xml` de surefire y failsafe), y `k8s-validate` valida también el overlay `aks` y
`k8s/observability` (los ServiceMonitor y PrometheusRule contra el catálogo de esquemas de CRDs fijado por commit).
