# check=skip=InvalidDefaultArgInFrom

# The Makefile supplies the required digest-pinned BASE_IMAGE argument: the
# Apache variant of wodby/php, which serves the application and runs PHP-FPM in
# one container.
ARG BASE_IMAGE

# Mautic's recommended Composer project. Its Composer scripts install the npm
# packages and build Mautic's JavaScript and CSS, so this stage has Node.js.
FROM ${BASE_IMAGE} AS build

ARG MAUTIC_VER

USER root

RUN apk add --no-cache nodejs npm

USER wodby

# An npm package Mautic uses reports its installations to IBM unless told not to.
ENV IBM_TELEMETRY_DISABLED=true \
    COMPOSER_HOME=/tmp/composer

# Composer refuses to install a package with a known security advisory. Mautic
# requires versions of two packages that have no fixed release it can use:
# - guzzlehttp/guzzle ~7.15.2 (fixes are in 7.16 to 7.19; the Proxy header
#   advisory PKSA-m2sm-vwsc-j9wy affects only CLI application servers, and
#   this image serves Mautic through PHP-FPM);
# - robrichards/xmlseclibs ^3.0, through its SAML library (fixes are in 4.x).
# Ignore exactly these advisories, so a new one still stops the build. Remove
# each package's IDs once Mautic allows a fixed release of it.
RUN set -ex; \
    composer config -g policy.advisories.ignore-id --json '[ \
        "PKSA-w3q2-571g-f8mk", \
        "PKSA-ts7w-qjfc-3p2g", \
        "PKSA-3rbx-zm6m-g9fw", \
        "PKSA-qbjw-g7cw-56zd", \
        "PKSA-3vmw-783p-b41f", \
        "PKSA-m2sm-vwsc-j9wy", \
        \
        "PKSA-jw3d-1qpm-mz68", \
        "PKSA-s8y7-2chw-1rg9", \
        "PKSA-z2rb-kv94-fmmm", \
        "PKSA-6tmd-gxtt-h199", \
        "PKSA-qm13-mzrz-mrcy", \
        "PKSA-b8d5-f8d4-sfzq", \
        "PKSA-3ppy-xmkz-gb4w" \
    ]'

RUN set -ex; \
    composer create-project "mautic/recommended-project:${MAUTIC_VER}" /var/www/html \
        --no-interaction --no-progress --no-dev; \
    # Assets are built; the packages that built them aren't needed. \
    rm -rf node_modules /tmp/composer /home/wodby/.npm; \
    # The asset commands leave a cache compiled before Mautic has settings. \
    # Each container compiles its own on the first request. \
    rm -rf var/cache/*

FROM ${BASE_IMAGE}

ARG MAUTIC_VER

ENV MAUTIC_VER="${MAUTIC_VER}" \
    APACHE_DOCUMENT_ROOT="/var/www/html/docroot" \
    \
    # PHP-FPM runs as the owner of the code, like Mautic's console commands, \
    # so the cache, settings and files any of them write stay writable by the \
    # others. \
    PHP_FPM_USER="wodby" \
    # Mautic's settings file reads the database and address from the environment. \
    PHP_FPM_CLEAR_ENV="no" \
    # Imports, exports and installation take longer than PHP's default limit. \
    PHP_MAX_EXECUTION_TIME="300" \
    PHP_UPLOAD_MAX_FILESIZE="64M" \
    PHP_POST_MAX_SIZE="64M" \
    # Mautic's installer asks for both. \
    PHP_ZEND_ASSERTIONS="-1" \
    PHP_ZEND_EXCEPTION_IGNORE_ARGS="1"

COPY --from=build --chown=wodby:wodby /var/www/html /var/www/html
COPY --chown=wodby:wodby share/parameters_local.php /var/www/html/config/parameters_local.php
COPY apache/mautic.conf /etc/apache2/conf.d/mautic.conf
COPY bin /usr/local/bin/

# Mautic's settings, uploads, language packs, imports and logs are kept in the
# files directory, a volume shared by every replica and worker, so they outlive
# the container. The generated assets in docroot/media stay in the image.
RUN set -ex; \
    cd /var/www/html; \
    ln -s "${FILES_DIR}/config/local.php" config/local.php; \
    for link in \
        "docroot/media/files:${FILES_DIR}/media/files" \
        "docroot/media/images:${FILES_DIR}/media/images" \
        "docroot/translations:${FILES_DIR}/translations" \
        "var/import:${FILES_DIR}/import" \
        "var/logs:${FILES_DIR}/logs"; \
    do \
        path="${link%%:*}"; \
        rm -rf "${path}"; \
        mkdir -p "$(dirname "${path}")"; \
        ln -s "${link#*:}" "${path}"; \
    done
