#!/bin/sh
# Backup do banco + anexos.  Uso: ./scripts/backup.sh [pasta_destino]
# Agende na VPS com cron, ex.: 0 3 * * * cd /opt/mantis-docker && ./scripts/backup.sh
set -eu
cd "$(dirname "$0")/.."

DEST="${1:-./backups}"
STAMP="$(date +%Y%m%d-%H%M%S)"
mkdir -p "$DEST"

docker compose exec -T db sh -c \
  'mariadb-dump -u root -p"$MARIADB_ROOT_PASSWORD" --single-transaction --routines "$MARIADB_DATABASE"' \
  | gzip > "$DEST/mantis-db-$STAMP.sql.gz"

docker compose exec -T mantis tar czf - -C /var/www uploads > "$DEST/mantis-uploads-$STAMP.tar.gz"

# mantém os últimos 14 backups
ls -1t "$DEST"/mantis-db-*.sql.gz 2>/dev/null | tail -n +15 | xargs -r rm -f
ls -1t "$DEST"/mantis-uploads-*.tar.gz 2>/dev/null | tail -n +15 | xargs -r rm -f

echo "Backup criado em $DEST ($STAMP)"
