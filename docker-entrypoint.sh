#!/bin/sh
# Gera o config_inc.php do MantisBT a partir das variáveis de ambiente
set -eu

CFG=/var/www/html/config/config_inc.php

: "${MANTIS_DB_HOST:=db}"
: "${MANTIS_DB_NAME:=mantis}"
: "${MANTIS_DB_USER:=mantis}"
: "${MANTIS_DB_PASSWORD:?Defina MANTIS_DB_PASSWORD}"
: "${MANTIS_CRYPTO_SALT:?Defina MANTIS_CRYPTO_SALT (ex.: openssl rand -base64 48)}"
: "${MANTIS_BASE_URL:=}"
: "${MANTIS_TITLE:=MantisBT}"
: "${MANTIS_ADMIN_EMAIL:=admin@example.com}"
: "${MANTIS_FROM_EMAIL:=noreply@example.com}"
: "${MANTIS_FROM_NAME:=MantisBT}"
: "${MANTIS_LANGUAGE:=portuguese_brazil}"
: "${MANTIS_SMTP_HOST:=}"
: "${MANTIS_SMTP_PORT:=587}"
: "${MANTIS_SMTP_USER:=}"
: "${MANTIS_SMTP_PASSWORD:=}"
: "${MANTIS_SMTP_SECURE=tls}"   # vazio = sem criptografia
: "${MANTIS_ENABLE_ADMIN:=true}"
: "${TZ:=America/Sao_Paulo}"

# Escapa aspas simples / barras para strings PHP
q() { printf '%s' "$1" | sed "s/\\\\/\\\\\\\\/g; s/'/\\\\'/g"; }

if [ -n "$MANTIS_SMTP_HOST" ]; then
  MAIL_BLOCK="\$g_phpMailer_method = PHPMAILER_METHOD_SMTP;
\$g_smtp_host = '$(q "$MANTIS_SMTP_HOST")';
\$g_smtp_port = $(printf '%d' "$MANTIS_SMTP_PORT");
\$g_smtp_username = '$(q "$MANTIS_SMTP_USER")';
\$g_smtp_password = '$(q "$MANTIS_SMTP_PASSWORD")';
\$g_smtp_connection_mode = '$(q "$MANTIS_SMTP_SECURE")';
\$g_enable_email_notification = ON;"
else
  MAIL_BLOCK="\$g_enable_email_notification = OFF;"
fi

if [ -n "$MANTIS_BASE_URL" ]; then
  URL_LINE="\$g_path = '$(q "${MANTIS_BASE_URL%/}")/';"
else
  URL_LINE="# \$g_path detectado automaticamente"
fi

cat > "$CFG" <<EOF
<?php
# ARQUIVO GERADO AUTOMATICAMENTE pelo docker-entrypoint.sh a cada start.
# Não edite aqui: use variáveis de ambiente (.env) ou config/config_local.php

\$g_hostname      = '$(q "$MANTIS_DB_HOST")';
\$g_db_type       = 'mysqli';
\$g_database_name = '$(q "$MANTIS_DB_NAME")';
\$g_db_username   = '$(q "$MANTIS_DB_USER")';
\$g_db_password   = '$(q "$MANTIS_DB_PASSWORD")';

\$g_crypto_master_salt = '$(q "$MANTIS_CRYPTO_SALT")';
$URL_LINE

\$g_window_title     = '$(q "$MANTIS_TITLE")';
\$g_default_language = '$(q "$MANTIS_LANGUAGE")';
\$g_default_timezone = '$(q "$TZ")';

\$g_webmaster_email     = '$(q "$MANTIS_ADMIN_EMAIL")';
\$g_from_email          = '$(q "$MANTIS_FROM_EMAIL")';
\$g_from_name           = '$(q "$MANTIS_FROM_NAME")';
\$g_return_path_email   = '$(q "$MANTIS_FROM_EMAIL")';
$MAIL_BLOCK

# Anexos gravados em disco (volume persistente)
\$g_file_upload_method = DISK;
\$g_absolute_path_default_upload_folder = '/var/www/uploads/';
\$g_max_file_size = 20 * 1024 * 1024;

# Atrás de proxy reverso com HTTPS (Caddy na VPS)
if( isset( \$_SERVER['HTTP_X_FORWARDED_PROTO'] ) && \$_SERVER['HTTP_X_FORWARDED_PROTO'] === 'https' ) {
	\$_SERVER['HTTPS'] = 'on';
}

if( file_exists( __DIR__ . '/config_local.php' ) ) {
	require_once( __DIR__ . '/config_local.php' );
}
EOF
chown www-data:www-data "$CFG"
chmod 640 "$CFG"

# Pasta /admin: necessária para instalar/atualizar o banco. Desative em produção.
# Desativada, ela sai do web root (o Mantis deixa de mostrar o aviso
# "Diretório Admin deve ser removido"); ativada, volta para o lugar.
ADMIN_DIR=/var/www/html/admin
ADMIN_PARKED=/var/www/admin.disabled
if [ "$MANTIS_ENABLE_ADMIN" = "true" ]; then
  if [ ! -d "$ADMIN_DIR" ] && [ -d "$ADMIN_PARKED" ]; then
    mv "$ADMIN_PARKED" "$ADMIN_DIR"
  fi
  rm -f "$ADMIN_DIR/.htaccess"
elif [ -d "$ADMIN_DIR" ]; then
  rm -rf "$ADMIN_PARKED"
  mv "$ADMIN_DIR" "$ADMIN_PARKED"
fi

# Apache prefork: limita processos simultâneos (cada um atende 1 requisição).
# O padrão da imagem (150) pode tomar CPU/RAM de outros sistemas da VPS.
: "${APACHE_MAX_WORKERS:=60}"
APACHE_MAX_WORKERS=$(printf '%d' "$APACHE_MAX_WORKERS")
printf '%s\n' \
  '<IfModule mpm_prefork_module>' \
  "    ServerLimit            $APACHE_MAX_WORKERS" \
  "    MaxRequestWorkers      $APACHE_MAX_WORKERS" \
  '    MaxConnectionsPerChild 1000' \
  '</IfModule>' > /etc/apache2/conf-enabled/zz-mpm-limits.conf

# Garante permissão de escrita nos anexos (volume)
chown www-data:www-data /var/www/uploads

exec docker-php-entrypoint "$@"
