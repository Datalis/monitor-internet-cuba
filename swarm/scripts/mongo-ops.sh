#!/bin/bash
# Operaciones puntuales sobre la base. Se ejecuta en un contenedor de la imagen de Mongo
# conectado a la red interna del stack (ver README.md).
#   mongo-ops.sh check                      conteos, tipo de `metrics` y TTL
#   mongo-ops.sh restore <archive.gz>       REEMPLAZA las colecciones por las del archive
#   mongo-ops.sh export-since <ISO> <dir>   exporta metrics y notes desde esa fecha UTC
#   mongo-ops.sh import <dir>               importa lo exportado por export-since
# `import` no es repetible: una coleccion time-series no exige _id unicos y una segunda
# importacion duplicaria las medidas. Por eso se niega si ya estan en la base.
# shellcheck disable=SC2016  # $ de JavaScript y JSON, no de bash
set -euo pipefail

MONGO_URI="${MONGO_URI:-mongodb://monitor-mongo:27017}"
DB=cuba_monitor

usage() { sed -n '2,10p' "$0"; exit 2; }
sh_eval() { mongosh "$MONGO_URI/$DB" --quiet --eval "$1"; }

case "${1:-}" in
  check)
    sh_eval '
      const info = db.getCollectionInfos({ name: "metrics" })[0];
      print("metrics.type=" + (info ? info.type : "NO EXISTE"));
      const ttl = info && info.options.expireAfterSeconds;
      print("metrics.ttl=" + (ttl === undefined ? "ninguno" : ttl));
      ["metrics", "cells", "notes", "alerts"].forEach(c => print(c + "=" + db[c].countDocuments({})));
      db.metrics.aggregate([
        { $group: { _id: "$metadata.source", n: { $sum: 1 }, last: { $max: "$timestamp" } } },
        { $sort: { _id: 1 } },
      ]).forEach(r => print("  " + r._id + "=" + r.n + " ultimo=" + r.last.toISOString()));
      quit(info && info.type === "timeseries" && ttl === undefined ? 0 : 1);'
    ;;
  restore)
    [ $# -eq 2 ] || usage
    gzip -t "$2"
    mongorestore --uri="$MONGO_URI" --archive="$2" --gzip --nsInclude="$DB.*" --drop --stopOnError
    ;;
  export-since)
    [ $# -eq 3 ] || usage
    [[ "$2" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] \
      || { echo "Fecha no valida, formato 2026-01-31T08:00:00Z: $2" >&2; exit 2; }
    mkdir -p "$3"
    mongoexport --uri="$MONGO_URI/$DB" -c metrics --jsonFormat=canonical \
      --query "{\"timestamp\":{\"\$gte\":{\"\$date\":\"$2\"}}}" --out="$3/metrics.json"
    mongoexport --uri="$MONGO_URI/$DB" -c notes --jsonFormat=canonical \
      --query "{\"generated_at\":{\"\$gte\":{\"\$date\":\"$2\"}}}" --out="$3/notes.json"
    wc -l "$3"/*.json
    ;;
  import)
    [ $# -eq 2 ] || usage
    if [ -s "$2/metrics.json" ]; then
      first="$(sed -nE '1s/.*"_id":\{"\$oid":"([0-9a-f]{24})"\}.*/\1/p' "$2/metrics.json")"
      [ -n "$first" ] || { echo "metrics.json no tiene el formato esperado" >&2; exit 1; }
      sh_eval "quit(db.metrics.findOne({ _id: ObjectId('$first') }) ? 1 : 0)" \
        || { echo "Estas medidas ya estan en la base (o Mongo no responde); no se importa nada." >&2; exit 1; }
      mongoimport --uri="$MONGO_URI/$DB" -c metrics --stopOnError --file="$2/metrics.json"
    fi
    if [ -s "$2/notes.json" ]; then
      mongoimport --uri="$MONGO_URI/$DB" -c notes --mode=upsert --stopOnError --file="$2/notes.json"
    fi
    ;;
  *) usage ;;
esac
