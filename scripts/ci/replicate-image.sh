#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# Replica una imagen YA PUBLICADA (por digest) en otros registros, SIN reconstruirla (job publish-image del CI).
#
#   SOURCE=ghcr.io/owner/charmeetchic-api DIGEST=sha256:... SHA_TAG=sha-abc1234 TAGS_FILE=tags.txt \
#     scripts/ci/replicate-image.sh docker.io/usuario/charmeetchic-api miacr.azurecr.io/charmeetchic-api
#
#   SOURCE     repositorio de origen (GHCR), donde ${SOURCE}@${DIGEST} ya existe.
#   DIGEST     digest del índice OCI publicado (sha256:...).
#   SHA_TAG    tag inmutable sha-<commit>.
#   TAGS_FILE  un tag por línea; acepta tags solos (develop) o referencias completas (ghcr.io/x/y:develop): se
#              toma lo que va después del último ':' del nombre. Debe incluir SHA_TAG.
#   Argumentos: los repositorios de destino (Docker Hub, ACR...).
#
# `docker buildx imagetools create` con UNA sola fuente y sin anotaciones copia el índice tal cual, con sus blobs,
# de un registro a otro: el digest en el destino es EXACTAMENTE el mismo (misma imagen, SBOM y provenance). Así,
# "la imagen de Docker Hub" y "la de ACR" son la misma que se probó, se escaneó y se desplegó desde GHCR.
#
# Inmutabilidad de sha-<commit>: si en un destino ya existe con OTRO digest, el script falla y no lo sobrescribe.
# Si existe con el mismo digest (re-run), solo se agregan los tags que falten. Si la consulta falla por cualquier
# otro motivo (repositorio nuevo, error de red), se copia: el contenido copiado es el digest canónico de GHCR, y
# si las credenciales o el registro fallan, la propia copia falla y el job termina en rojo.
# Al final se comprueba que CADA tag de CADA destino apunta exactamente a DIGEST.
# -----------------------------------------------------------------------------
set -euo pipefail

: "${SOURCE:?Falta SOURCE (repositorio de origen)}"
: "${DIGEST:?Falta DIGEST (sha256:...)}"
: "${SHA_TAG:?Falta SHA_TAG (sha-<commit>)}"
: "${TAGS_FILE:?Falta TAGS_FILE (un tag por línea)}"
[ "$#" -ge 1 ] || { echo "Uso: $0 <repositorio-destino>..." >&2; exit 2; }

# Nombres de tag (sin el repositorio), sin duplicados y con sha-<commit> siempre incluido.
mapfile -t tags < <({ echo "$SHA_TAG"; sed -e 's/[[:space:]]//g' -e '/^$/d' -e 's#^.*/[^:]*:##' -e 's#^[^/]*:##' "$TAGS_FILE"; } | awk '!seen[$0]++')

for target in "$@"; do
  echo "==> ${target}: ${tags[*]}"
  if existing=$(docker buildx imagetools inspect "${target}:${SHA_TAG}" --format '{{.Manifest.Digest}}' 2>/dev/null); then
    if [ "$existing" != "$DIGEST" ]; then
      echo "::error title=Tag inmutable con otro contenido::${target}:${SHA_TAG} ya existe con ${existing} y no con ${DIGEST}. No se sobrescribe un sha-<commit>."
      exit 1
    fi
    echo "    ${target}:${SHA_TAG} ya existe con el mismo digest (re-run): solo se agregan los tags que falten."
  fi

  args=()
  for t in "${tags[@]}"; do args+=(-t "${target}:${t}"); done
  docker buildx imagetools create "${args[@]}" "${SOURCE}@${DIGEST}"

  for t in "${tags[@]}"; do
    got=$(docker buildx imagetools inspect "${target}:${t}" --format '{{.Manifest.Digest}}')
    if [ "$got" != "$DIGEST" ]; then
      echo "::error::${target}:${t} quedó con ${got} y no con ${DIGEST}"
      exit 1
    fi
    echo "    ${target}:${t} -> ${got}"
  done
done
