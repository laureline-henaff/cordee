# Fonctions partagées par les scripts du bot de migration (.github/workflows/migrations.yml).
# À charger avec `. .github/migrations/commun.sh` depuis la racine du dépôt.

RACINE=$(git rev-parse --show-toplevel)
FRONT="$RACINE/front-office"
BACK="$RACINE/back-office"
BDD="$RACINE/.github/migrations/versions-bdd.env"

# Téléchargement avec nouvelles tentatives espacées (Maven Central répond parfois 429).
telecharger() {
  curl -fsSL --proto '=https' --retry 8 --retry-all-errors --retry-max-time 300 "$@"
}

# Avertissement GitHub Actions : la filière est sautée, les autres continuent.
sauter() {
  echo "::warning::$1 : filière sautée pour ce passage."
}

# Version de Spring Boot : parent Maven spring-boot-starter-parent, ou plugin Gradle org.springframework.boot.
version_spring_boot() {
  if [ -f "$FRONT/pom.xml" ]; then
    tr -d '\n\r' < "$FRONT/pom.xml" \
      | grep -oE '<artifactId>spring-boot-starter-parent</artifactId>[[:space:]]*<version>[^<]+' \
      | sed 's/.*<version>//' | head -n 1
  else
    cat "$FRONT"/build.gradle* 2>/dev/null \
      | grep -oE "id[ (]*['\"]org\.springframework\.boot['\"][ )]*version[ (]*['\"][^'\"]+" \
      | grep -oE "[0-9][^'\"]*$" | head -n 1
  fi
}

# Version de PHP du back-office (X.Y) : config.platform.php de composer.json.
version_php() {
  jq -r '.config.platform.php // empty' "$BACK/composer.json" | cut -d. -f1,2
}

# Version majeure de Laravel installée (composer.lock).
version_laravel() {
  jq -r '.packages[] | select(.name == "laravel/framework") | .version' "$BACK/composer.lock" \
    | sed 's/^v//' | cut -d. -f1
}

# Versions de MySQL et de MariaDB vérifiées (versions-bdd.env).
version_bdd() {
  sed -n "s/^$1=//p" "$BDD"
}

# Cycles d'un produit selon endoflife.date, du plus récent au plus ancien : « cycle dernière_version lts ».
cycles() {
  telecharger "https://endoflife.date/api/$1.json" | jq -r '.[] | "\(.cycle) \(.latest) \(.lts)"'
}

# Dernière version publiée d'un cycle de PHP (8.3 -> 8.3.37).
dernier_correctif_php() {
  cycles php | awk -v c="$1" '$1 == c { print $2; exit }'
}

# Vrai si la version $1 est strictement plus récente que $2.
plus_recente() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$1" ]
}

# Vrai si la version $2 du paquet Composer $1 n'est touchée par aucune alerte de sécurité
# connue de Packagist (Composer refuse d'installer les versions touchées).
version_sure() {
  alertes="${RUNNER_TEMP:-/tmp}/alertes-${1//\//-}.json"
  [ -s "$alertes" ] || telecharger "https://packagist.org/api/security-advisories/?packages[]=$1" > "$alertes" || return 2
  php -r '
    Phar::loadPhar($argv[1], "composer.phar");
    require "phar://composer.phar/vendor/autoload.php";
    $alertes = json_decode(file_get_contents($argv[2]), true)["advisories"][$argv[3]] ?? [];
    foreach ($alertes as $a) {
      if (Composer\Semver\Semver::satisfies($argv[4], $a["affectedVersions"])) exit(1);
    }
  ' "$(command -v composer)" "$alertes" "$1" "$2"
}
