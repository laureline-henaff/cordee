#!/bin/bash
# Vérifie tout le dépôt après une migration :
# - back-office : installation Composer, migrations et seeders Laravel sur MySQL puis sur
#   MariaDB (versions de versions-bdd.env), puis tests PHPUnit sur MySQL ;
# - front-office : compilation et tests Maven.
set -eo pipefail
. "$(dirname "$0")/commun.sh"
. "$BDD"

echo "::group::Démarrage de MySQL $MYSQL et de MariaDB $MARIADB"
docker rm -f verif-mysql verif-mariadb > /dev/null 2>&1 || true
docker run -d --name verif-mysql -p 127.0.0.1:3306:3306 \
  -e MYSQL_ROOT_PASSWORD=racine -e MYSQL_DATABASE=guidesmontagne "mysql:$MYSQL"
docker run -d --name verif-mariadb -p 127.0.0.1:3307:3306 \
  -e MARIADB_ROOT_PASSWORD=racine -e MARIADB_DATABASE=guidesmontagne "mariadb:$MARIADB"
# Prêt quand le serveur répond en TCP (le serveur temporaire d'initialisation n'écoute pas le réseau).
for i in $(seq 1 90); do
  docker exec verif-mysql mysqladmin -h127.0.0.1 -uroot -pracine ping > /dev/null 2>&1 \
    && docker exec verif-mariadb mariadb-admin -h127.0.0.1 -uroot -pracine ping > /dev/null 2>&1 \
    && break
  [ "$i" = 90 ] && { echo "::error::Les bases de données n'ont pas démarré."; docker logs verif-mysql | tail -20; docker logs verif-mariadb | tail -20; exit 1; }
  sleep 2
done
echo "::endgroup::"

echo "::group::Back-office : installation"
cd "$BACK"
composer install --no-interaction --no-progress
cp .env.example .env
php artisan key:generate --no-interaction
echo "::endgroup::"
export DB_CONNECTION=mysql DB_HOST=127.0.0.1 DB_DATABASE=guidesmontagne DB_USERNAME=root DB_PASSWORD=racine
for base in "MySQL 3306" "MariaDB 3307"; do
  set -- $base
  echo "::group::Back-office : migrations et seeders sur $1"
  DB_PORT=$2 php artisan migrate:fresh --seed --force --no-interaction
  echo "::endgroup::"
done
echo "::group::Back-office : tests PHPUnit (MySQL)"
DB_PORT=3306 php vendor/bin/phpunit
echo "::endgroup::"

echo "::group::Front-office : compilation et tests (base MySQL migrée par le back-office)"
cd "$FRONT"
chmod +x mvnw
SPRING_DATASOURCE_URL="jdbc:mysql://127.0.0.1:3306/guidesmontagne?serverTimezone=UTC" \
SPRING_DATASOURCE_USERNAME=root SPRING_DATASOURCE_PASSWORD=racine \
  ./mvnw -B -ntp verify
echo "::endgroup::"
