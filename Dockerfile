# syntax=docker/dockerfile:1
###############################################################################
# Production image — SBUFramer (LTI/Shibboleth HTML-game framer)
#
# Tech stack : PHP app that frames/serves uploaded HTML games with LTI grade
#              passback + Shibboleth/LTI identity. index.php frames a game from
#              games/<user>/<game>/; auth.php resolves identity; upload_handler.php
#              accepts HTML game uploads; gameState.php/get.php persist per-user
#              save state. A self-contained LTI integration is bundled under LTI/
#              (LTI.php, postLTI.php, its own OAuth). No database, no Composer.
# Web server : Apache (php:8.3-apache) — REQUIRED: the committed .htaccess uses a
#              core `<If "env('ENVIRONMENT') == 'local'">` block (dev mock) with
#              an `<Else>` real-Shibboleth block, which needs Apache + mod_php.
#
# Authentication: ALREADY HARDENED in the app. The .htaccess seeds mock
#   Shibboleth attrs ONLY when ENVIRONMENT=local (dev); otherwise (this image —
#   ENVIRONMENT is unset) it takes the `<Else>` branch = real Shibboleth via
#   `<IfModule mod_shib.c>` (inert without mod_shib), enforced at the ingress /
#   reverse proxy (Ansible-managed). Fail-closed. No secrets/DB baked in
#   (see .env.production.example).
#
# Served at the subdomain ROOT: the frontend uses relative paths and the LTI
# grade passback posts to /LTI/postLTI.php, which resolves to the BUNDLED
# LTI/postLTI.php at the docroot root — self-contained (no external LTI needed).
# The repo's `SBUFramer -> .` self-symlink (a production /SBUFramer/ path-prefix
# helper) is excluded from the image to avoid symlink recursion; the app adapts
# to a root deployment on its own.
#
# Runs non-root (www-data) on unprivileged port 8080.
###############################################################################
FROM php:8.3-apache

# --- Apache modules the app's .htaccess uses ---
RUN set -eux; \
    a2enmod rewrite headers

# --- Run as a non-root user on an unprivileged port (8080) ---
RUN set -eux; \
    sed -ri 's/^Listen 80$/Listen 8080/' /etc/apache2/ports.conf; \
    sed -ri 's/:80>/:8080>/' /etc/apache2/sites-available/000-default.conf

# --- Security hardening (suppress server tokens/signature, TRACE, ETag) ---
RUN set -eux; \
    { \
      echo 'ServerTokens Prod'; \
      echo 'ServerSignature Off'; \
      echo 'TraceEnable Off'; \
      echo 'FileETag None'; \
    } > /etc/apache2/conf-available/zzz-hardening.conf; \
    a2enconf zzz-hardening

# --- Docroot policy: parse .htaccess (AllowOverride All) for the auth
#     <If>/<Else> block; no dir listing; log to stdout/stderr ---
RUN set -eux; \
    { \
      echo '<Directory /var/www/html>'; \
      echo '    Options -Indexes +FollowSymLinks'; \
      echo '    AllowOverride All'; \
      echo '    Require all granted'; \
      echo '</Directory>'; \
      echo 'ErrorLog /dev/stderr'; \
      echo 'CustomLog /dev/stdout combined'; \
    } > /etc/apache2/conf-available/zzz-docroot.conf; \
    a2enconf zzz-docroot

# --- Application code. .dockerignore excludes .ddev/, .git/, .env*, Dockerfile,
#     the SBUFramer self-symlink, the dev/test artifacts (test_shib_check.php,
#     test_mail1@...json, logtest.html, logfile.txt), docs and OS junk. ---
COPY --chown=www-data:www-data . /var/www/html/

# --- Permissions: read-only app tree owned by www-data, plus a writable games/
#     dir where uploaded HTML games + per-user save state are stored (web-served
#     user content; mount a volume here in production for persistence) ---
RUN set -eux; \
    find /var/www/html -type d -exec chmod 0755 {} +; \
    find /var/www/html -type f -exec chmod 0644 {} +; \
    mkdir -p /var/www/html/games; \
    chown -R www-data:www-data /var/www/html/games; \
    chmod -R 0775 /var/www/html/games; \
    chown -R www-data:www-data /var/run/apache2 /var/log/apache2 /var/lock; \
    chmod -R g=u /var/run/apache2 /var/log/apache2 /var/lock

USER www-data
EXPOSE 8080
VOLUME ["/var/www/html/games"]

# php:apache base CMD = apache2-foreground
