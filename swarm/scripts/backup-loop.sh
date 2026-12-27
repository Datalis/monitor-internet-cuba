#!/bin/bash
# Copia diaria de cuba_monitor (servicio `backup` del stack): un archive en
# /backups/daily y, el dia 1, otro en /backups/monthly, con rotacion.
# Hace una copia al arrancar si hoy no hay ninguna.
#   backup-loop.sh          bucle diario a la hora BACKUP_AT (UTC)
#   backup-loop.sh --once   una copia y termina
set -uo pipefail

MONGO_URI="${MONGO_URI:-mongodb://monitor-mongo:27017}"
BACKUP_DIR="${BACKUP_DIR:-/backups}"
BACKUP_AT="${BACKUP_AT:-03:30}"
KEEP_DAILY="${KEEP_DAILY:-30}"
KEEP_MONTHLY="${KEEP_MONTHLY:-24}"
RETRY_SECONDS="${RETRY_SECONDS:-60}"
DB=cuba_monitor

log() { echo "[$(date -u '+%Y-%m-%dT%H:%M:%SZ')] $*"; }

# sleep en segundo plano: asi el contenedor atiende la parada al momento
pause() { sleep "$1" & wait $!; }
trap 'exit 0' TERM INT

rotate() {
  local dir="$1" keep="$2" old
  find "$dir" -maxdepth 1 -name "${DB}-*.archive.gz" -type f | sort -r | tail -n "+$((keep + 1))" \
    | while read -r old; do rm -f "$old"; log "rotado: $(basename "$old")"; done
}

dump_once() {
  local stamp target tmp
  stamp="$(date -u +%F)"
  target="$BACKUP_DIR/daily/${DB}-${stamp}.archive.gz"
  tmp="${target}.partial"

  # Una base vacia no debe producir copias ni desplazar a las buenas
  if ! mongosh "$MONGO_URI/$DB" --quiet --eval 'quit(db.metrics.findOne() ? 0 : 3)' > /dev/null; then
    log "ERROR: Mongo no responde o metrics esta vacia" >&2
    return 1
  fi
  if ! mongodump --uri="$MONGO_URI" --db="$DB" --archive="$tmp" --gzip --quiet \
      || [ ! -s "$tmp" ] || ! gzip -t "$tmp"; then
    rm -f "$tmp"
    log "ERROR: mongodump fallo o el archive no es valido" >&2
    return 1
  fi
  mv -f "$tmp" "$target"
  log "ok: $target ($(du -h "$target" | cut -f1))"
  if [ "$(date -u +%d)" = "01" ]; then
    cp -f "$target" "$BACKUP_DIR/monthly/"
  fi
  rotate "$BACKUP_DIR/daily" "$KEEP_DAILY"
  rotate "$BACKUP_DIR/monthly" "$KEEP_MONTHLY"
}

dump_with_retries() {
  local i
  for i in 1 2 3 4 5; do
    dump_once && return 0
    log "intento $i/5 fallido; reintento en ${RETRY_SECONDS}s"
    pause "$RETRY_SECONDS"
  done
  log "ERROR: sin copia de hoy" >&2
  return 1
}

mkdir -p "$BACKUP_DIR/daily" "$BACKUP_DIR/monthly" || exit 1

if [ "${1:-}" = "--once" ]; then
  dump_once
  exit
fi

[ -f "$BACKUP_DIR/daily/${DB}-$(date -u +%F).archive.gz" ] || dump_with_retries

while true; do
  now="$(date -u +%s)"
  next="$(date -u -d "today $BACKUP_AT" +%s)" || exit 1
  [ "$next" -gt "$now" ] || next="$(date -u -d "tomorrow $BACKUP_AT" +%s)"
  log "proxima copia: $(date -u -d "@$next" '+%F %H:%M') UTC"
  pause "$((next - now))"
  dump_with_retries
done
