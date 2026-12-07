# MantisBT em PHP 8.4 + Apache
# MantisBT 2.29.0 exige PHP >= 8.1 e é testado até PHP 8.5 (exclusive)
FROM php:8.4-apache

ARG MANTIS_VERSION=2.29.0
ARG MANTIS_SHA256=ed0953584d97a391d9d9df1f997818ccbeb25d7342bb4b3eda488a5fa99ee2b3

# Extensões PHP usadas pelo MantisBT (mysqli, gd p/ gráficos, soap p/ API SOAP,
# intl, zip, ldap opcional p/ autenticação LDAP)
RUN set -eux; \
    savedAptMark="$(apt-mark showmanual)"; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        unzip libpng-dev libjpeg62-turbo-dev libfreetype6-dev \
        libicu-dev libzip-dev libxml2-dev libldap2-dev; \
    docker-php-ext-configure gd --with-freetype --with-jpeg; \
    docker-php-ext-install -j"$(nproc)" mysqli gd intl zip soap ldap; \
    # remove pacotes -dev mantendo apenas as libs que as extensões usam
    apt-mark auto '.*' > /dev/null; \
    apt-mark manual $savedAptMark unzip; \
    find /usr/local/lib/php/extensions -name '*.so' -exec ldd {} + \
      | awk '/=>/ { so = $(NF-1); if (index(so, "/usr/local/") == 1) { next }; gsub("^/(usr/)?", "", so); printf "*%s\n", so }' \
      | sort -u | xargs -r dpkg-query --search \
      | cut -d: -f1 | sort -u | xargs -r apt-mark manual; \
    apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false; \
    rm -rf /var/lib/apt/lists/*

# Baixa o MantisBT oficial (SourceForge) e confere o checksum
RUN set -eux; \
    curl -fsSL -o /tmp/mantis.zip \
      "https://downloads.sourceforge.net/project/mantisbt/mantis-stable/${MANTIS_VERSION}/mantisbt-${MANTIS_VERSION}.zip"; \
    echo "${MANTIS_SHA256}  /tmp/mantis.zip" | sha256sum -c -; \
    unzip -q /tmp/mantis.zip -d /tmp; \
    rm -rf /var/www/html; \
    mv /tmp/mantisbt-${MANTIS_VERSION} /var/www/html; \
    rm -rf /tmp/mantis.zip /var/www/html/doc; \
    mkdir -p /var/www/uploads; \
    chown -R www-data:www-data /var/www/html /var/www/uploads

COPY php.ini /usr/local/etc/php/conf.d/zz-mantis.ini
COPY docker-entrypoint.sh /usr/local/bin/mantis-entrypoint
RUN sed -i "s/\r$//" /usr/local/bin/mantis-entrypoint \
 && chmod +x /usr/local/bin/mantis-entrypoint \
 && a2enmod rewrite headers remoteip \
 && printf '%s\n' \
      '# Respeita os .htaccess do MantisBT (proteção de core/, config/ e rewrite da API REST)' \
      '<Directory /var/www/html>' \
      '    AllowOverride All' \
      '</Directory>' \
      'RemoteIPHeader X-Forwarded-For' \
      'RemoteIPTrustedProxy 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16' \
      'ServerTokens Prod' \
      'ServerSignature Off' \
      'ServerName localhost' \
      > /etc/apache2/conf-enabled/zz-mantis.conf

VOLUME ["/var/www/uploads"]
EXPOSE 80

ENTRYPOINT ["mantis-entrypoint"]
CMD ["apache2-foreground"]
