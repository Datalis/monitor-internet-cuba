#!/bin/bash
# Restaura cuba_monitor en el PRIMER arranque de Mongo (directorio de datos vacio).
# La imagen oficial lo ejecuta contra un mongod temporal en localhost, como uid 999:
# el directorio debe ser 755, el archive 644 y este script 755.
#
# Si falla, el directorio de datos queda a medio inicializar y Mongo NO volvera a
# ejecutarlo: hay que vaciar el directorio antes de reintentar.
set -euo pipefail

ARCHIVE="${SEED_ARCHIVE:-/docker-entrypoint-initdb.d/mongo.archive.gz}"

if [ ! -r "$ARCHIVE" ]; then
  echo ">> ERROR: falta $ARCHIVE o no se puede leer; Mongo quedaria vacio." >&2
  exit 1
fi

echo ">> Restaurando cuba_monitor desde $ARCHIVE ..."
if ! mongorestore --archive="$ARCHIVE" --gzip --nsInclude='cuba_monitor.*' --stopOnError; then
  echo ">> ERROR: la restauracion fallo. Vaciar el directorio de datos antes de reintentar." >&2
  exit 1
fi
echo ">> Restauracion de Mongo completa."
