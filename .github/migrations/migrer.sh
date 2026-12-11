#!/bin/bash
# Applique une migration trouvée par recherche.sh (sauf Spring Boot, migré par OpenRewrite
# dans le workflow). Arguments : filière, version actuelle, version cible.
# Variable PHP_OUTILS : PHP récent (8.3 ou plus) qui fait tourner Rector, distinct du PHP du projet.
set -eo pipefail
. "$(dirname "$0")/commun.sh"
filiere=$1 actuelle=$2 cible=$3
PHP_CIBLE=${PHP_CIBLE:-$(version_php)}

# Rector (règles de migration du code PHP) installé à part, hors des dépendances du projet.
rector() { # contenu de la configuration RectorConfig::configure()…
  # Rector charge l'autoload du projet, qui refuse un PHP plus ancien que celui du projet :
  # on prend le plus récent des deux.
  version() { "$1" -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;'; }
  plus_recente "$(version php)" "$(version "$PHP_OUTILS")" && PHP_OUTILS=php
  outils="${RUNNER_TEMP:-/tmp}/rector"
  mkdir -p "$outils"
  [ -f "$outils/composer.json" ] || echo '{}' > "$outils/composer.json"
  # Règles Laravel : paquet driftingly/rector-laravel, ou déjà incluses dans Rector
  # (les versions récentes de Rector l'embarquent et refusent alors le paquet séparé).
  "$PHP_OUTILS" "$(command -v composer)" require -n -q -d "$outils" rector/rector driftingly/rector-laravel \
    || "$PHP_OUTILS" "$(command -v composer)" require -n -q -d "$outils" rector/rector
  cat > "$outils/rector.php" <<PHP
<?php
require '$outils/vendor/autoload.php';
use Rector\Config\RectorConfig;
return RectorConfig::configure()
    ->withPaths(array_filter(array_map(fn (\$d) => '$BACK/' . \$d, ['app', 'bootstrap', 'config', 'database', 'routes', 'tests']), 'is_dir'))
    ->withSkip(['$BACK/bootstrap/cache'])
    $1;
PHP
  (cd "$BACK" && "$PHP_OUTILS" "$outils/vendor/bin/rector" process --config "$outils/rector.php" \
    --autoload-file "$BACK/vendor/autoload.php" --no-progress-bar --no-diffs)
}

# Version de PHP du back-office : contrainte « php » et config.platform.php (dernier correctif
# du cycle). Modifié avec Composer lui-même, pour garder la mise en forme de composer.json.
fixer_php() {
  correctif=$(dernier_correctif_php "$1")
  [ -n "$correctif" ] || { echo "::error::Version de PHP $1 inconnue."; exit 1; }
  composer config --no-interaction -d "$BACK" platform.php "$correctif"
  composer require --no-update --no-interaction -d "$BACK" "php:^$1"
}

# Paquets directs (hors php, ext-* et laravel/framework) de require ou de require-dev.
paquets() {
  jq -r --arg section "$1" '.[$section] // {} | keys[] | select(test("^(php|ext-.+|laravel/framework)$") | not)' "$BACK/composer.json"
}

# Contraintes « paquet:^majeure.mineure » d'après les versions installées (composer.lock).
contraintes_installees() {
  for p in "$@"; do
    v=$(jq -r --arg p "$p" '(.packages + ."packages-dev")[] | select(.name == $p) | .version' "$BACK/composer.lock" \
      | sed 's/^v//' | cut -d. -f1,2)
    echo "$p:^$v"
  done
}

phpunit_majeure() {
  jq -r '.packages[] | select(.name == "phpunit/phpunit") | .version' "$BACK/composer.lock" 2>/dev/null \
    | sed 's/^v//' | cut -d. -f1
}

case $filiere in
  laravel)
    # PHP minimum de Laravel $cible, s'il est plus récent que celui du projet.
    [ "$PHP_CIBLE" != "$(version_php)" ] && fixer_php "$PHP_CIBLE"
    phpunit_avant=$(phpunit_majeure)
    # laravel/framework ^$cible.0, et toutes les autres dépendances libérées puis resserrées
    # sur la dernière version compatible (Sanctum, Collision, Ignition, PHPUnit…).
    prod=$(paquets require)
    dev=$(paquets require-dev)
    composer require --no-update --no-interaction -d "$BACK" "laravel/framework:^$cible.0" $(printf '%s:* ' $prod)
    [ -z "$dev" ] || composer require --dev --no-update --no-interaction -d "$BACK" $(printf '%s:* ' $dev)
    composer update --with-all-dependencies --no-interaction --no-scripts -d "$BACK"
    composer require --no-update --no-interaction -d "$BACK" "laravel/framework:^$cible.0" $(contraintes_installees $prod)
    [ -z "$dev" ] || composer require --dev --no-update --no-interaction -d "$BACK" $(contraintes_installees $dev)
    composer update --lock --no-interaction --no-scripts -d "$BACK"
    composer dump-autoload --no-interaction -d "$BACK"
    if [ "$(phpunit_majeure)" != "$phpunit_avant" ] && [ -f "$BACK/phpunit.xml" ]; then
      (cd "$BACK" && php vendor/bin/phpunit --migrate-configuration) || true
      rm -f "$BACK/phpunit.xml.bak"
    fi
    # Règles Rector de Laravel et de PHPUnit correspondant aux versions désormais installées.
    rector '->withComposerBased(laravel: true, phpunit: true)'
    ;;
  php)
    fixer_php "$cible"
    composer update --with-all-dependencies --no-interaction -d "$BACK"
    # Règles Rector de modernisation du code jusqu'à PHP $cible.
    rector "->withPhpSets(php${cible/./}: true)"
    ;;
  composer)
    composer update --with-all-dependencies --no-interaction -d "$BACK"
    ;;
  mysql|mariadb)
    variable=$(echo "$filiere" | tr '[:lower:]' '[:upper:]')
    sed -i "s/^$variable=.*/$variable=$cible/" "$BDD"
    ;;
  *)
    echo "::error::Filière inconnue : $filiere."
    exit 1
    ;;
esac
