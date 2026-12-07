#!/bin/sh
# Restaura banco (e opcionalmente anexos) de um backup.
# Uso: ./scripts/restore.sh backups/mantis-db-XXXX.sql.gz [backups/mantis-uploads-XXXX.tar.gz]
# Serve também para migrar do ambiente local para a VPS.
set -eu
cd "$(dirname "$0")/.."

DB_DUMP="${1:?informe o arquivo .sql.gz}"
UPLOADS="${2:-}"

echo "ATENÇÃO: isto substitui o banco atual. Ctrl+C para cancelar (5s)..."; sleep 5

gunzip -c "$DB_DUMP" | docker compose exec -T db sh -c \
  'mariadb -u root -p"$MARIADB_ROOT_PASSWORD" "$MARIADB_DATABASE"'

if [ -n "$UPLOADS" ]; then
  docker compose exec -T mantis sh -c 'rm -rf /var/www/uploads/* && tar xzf - -C /var/www && chown -R www-data:www-data /var/www/uploads' < "$UPLOADS"
fi
echo "Restauração concluída."
