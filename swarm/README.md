# Despliegue en Docker Swarm

| Archivo | Para qué sirve |
|---|---|
| `docker-compose.swarm.yml` | Stack: `monitor-mongo`, `etl`, `web-api` y `backup` |
| `deploy.sh` | Valida el `.env` y los directorios, y despliega (`--check` solo valida) |
| `.env.example` | Plantilla de configuración |
| `seed/mongo/10-restore.sh` | Restaura la base en el primer arranque |
| `scripts/backup-loop.sh` | Copia diaria con rotación |
| `scripts/mongo-ops.sh` | Comprobar, restaurar, exportar e importar datos |

Las imágenes las publica `.github/workflows/docker-image.yml` al actualizar `main`.

## Directorios

```
STACK_DIR/
├── docker-compose.swarm.yml, deploy.sh, .env (600)
├── data/mongo/                  datos de Mongo; desde su nodo se ven en DB_DIR/mongo
├── seed/mongo/                  10-restore.sh (755) y mongo.archive.gz (644)
├── scripts/                     backup-loop.sh y mongo-ops.sh
└── backups/{daily,monthly}/
```

La semilla es un volcado hecho con `mongodump --db=cuba_monitor --archive --gzip`. Solo se
usa si `data/mongo` está vacío. Mongo la lee como uid 999: los directorios deben ser 755.

## Desplegar o actualizar

```bash
cd "$STACK_DIR"
./deploy.sh --check
./deploy.sh
docker stack services internet-monitor
```

Para cambiar de versión, editar `IMAGE_TAG` en `.env` y repetir. Conviene cambiar también
`ETL_REPLICAS` en `.env` y no con `docker service scale`, porque el siguiente despliegue
vuelve al valor del archivo.

## Operaciones sobre la base

`mongo-ops.sh` corre en un contenedor temporal conectado a la red del stack. Desde un manager:

```bash
STACK_DIR=<ruta-del-stack>
docker service create -d --name monitor-job --mode replicated-job --restart-condition none \
  --network internet-monitor_internal \
  --mount type=bind,src="$STACK_DIR",dst=/stack \
  mongo:7.0.30 bash /stack/scripts/mongo-ops.sh check
docker service ps monitor-job          # esperar a Complete (o Failed)
docker service logs --raw monitor-job
docker service rm monitor-job
```

`restore` reemplaza las colecciones actuales: parar antes `etl` y `web-api`.

Antes de tocar la retención de datos, leer [`mongo/README.md`](../mongo/README.md).
