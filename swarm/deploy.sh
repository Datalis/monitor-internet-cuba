#!/usr/bin/env bash
# Despliega el stack. Vive junto a docker-compose.swarm.yml y .env en STACK_DIR.
#   ./deploy.sh            valida y despliega
#   ./deploy.sh --check    solo valida: no despliega ni muestra valores
# Requiere `docker login` previo en el manager (imagenes privadas).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="${SCRIPT_DIR}/docker-compose.swarm.yml"
ENV_FILE="${ENV_FILE:-${SCRIPT_DIR}/.env}"
STACK_NAME="internet-monitor"

fail() { echo "Error: $*" >&2; exit 1; }

case "${1:-}" in
  ""|--check) ;;
  *) fail "opcion desconocida: $1" ;;
esac

[ -f "$ENV_FILE" ] || fail "no existe ${ENV_FILE}"

# `docker stack deploy` no lee .env. Se lee como texto, sin `source`, para que un valor
# con $, & o espacios no se ejecute ni se corte. El .env manda sobre el entorno.
while IFS= read -r line || [ -n "$line" ]; do
  line="${line%$'\r'}"
  [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
  [[ "$line" =~ ^(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || fail "linea no valida en .env (no se muestra)"
  key="${BASH_REMATCH[2]}"
  value="${BASH_REMATCH[3]}"
  if [[ "$value" =~ ^\"(.*)\"[[:space:]]*$ || "$value" =~ ^\'(.*)\'[[:space:]]*$ ]]; then
    value="${BASH_REMATCH[1]}"
  else
    value="${value%%[[:space:]]#*}"
    value="${value%"${value##*[![:space:]]}"}"
  fi
  export "$key=$value"
done < "$ENV_FILE"

for var in REGISTRY IMAGE_PREFIX IMAGE_TAG APP_DOMAIN TRAEFIK_NETWORK \
    STACK_DIR DB_DIR DB_CONSTRAINT ETL_REPLICAS \
    CLOUDFLARE_API_TOKEN PUBLIC_API_KEYS INTERNAL_API_SECRET; do
  [ -n "${!var:-}" ] || fail "${var} no esta definida en .env"
  [[ "${!var}" != *"<"*">"* ]] || fail "${var} conserva el marcador de .env.example"
done
[[ "$ETL_REPLICAS" =~ ^[01]$ ]] || fail "ETL_REPLICAS debe ser 0 o 1"

for var in OPENAI_API_KEY SLACK_BOT_TOKEN SLACK_CHANNEL_ID OPENCELLID_TOKEN; do
  [ -n "${!var:-}" ] || echo "Aviso: ${var} vacia; esa funcion queda desactivada" >&2
done

for path in seed/mongo/10-restore.sh scripts/backup-loop.sh backups data/mongo; do
  [ -e "${STACK_DIR}/${path}" ] || fail "falta ${STACK_DIR}/${path}"
done
# Con el directorio de datos vacio, sin semilla Mongo arrancaria sin datos
if [ ! -e "${STACK_DIR}/data/mongo/WiredTiger" ] && [ ! -s "${STACK_DIR}/seed/mongo/mongo.archive.gz" ]; then
  fail "no hay datos en ${STACK_DIR}/data/mongo ni semilla en seed/mongo/mongo.archive.gz"
fi

docker stack config -c "$COMPOSE_FILE" > /dev/null || fail "el compose no es valido"
echo "Stack ${STACK_NAME}: ${REGISTRY}/${IMAGE_PREFIX}-{api,etl}:${IMAGE_TAG}, ETL_REPLICAS=${ETL_REPLICAS}, dominio ${APP_DOMAIN}"
[ "${1:-}" != "--check" ] || { echo "Validacion correcta; no se ha desplegado nada."; exit 0; }

docker stack deploy -c "$COMPOSE_FILE" "$STACK_NAME" --with-registry-auth
