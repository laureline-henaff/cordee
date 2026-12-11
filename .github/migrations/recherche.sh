#!/bin/bash
# Cherche la prochaine migration à faire, dans cet ordre : Spring Boot, Laravel, PHP,
# dépendances Composer, MySQL, MariaDB. Une seule migration par passage : le bot se
# relance après chaque fusion pour la suivante.
# Une migration dont la branche existe déjà (pull request en attente de relecture) est
# sautée : les autres continuent.
# Écrit dans $GITHUB_OUTPUT : filiere, actuelle, cible, branche, titre, php (et note).
set -eo pipefail
. "$(dirname "$0")/commun.sh"

php_actuelle=$(version_php)
NOTE=""

proposer() { # filière, actuelle, cible, branche, titre, PHP de la migration
  if git ls-remote --exit-code --heads origin "$4" > /dev/null; then
    echo "  → $5 : la branche $4 existe déjà, migration en attente de relecture."
    return 0
  fi
  echo "  → $5."
  {
    echo "filiere=$1"
    echo "actuelle=$2"
    echo "cible=$3"
    echo "branche=$4"
    echo "titre=$5"
    echo "php=$6"
    [ -z "$NOTE" ] || echo "note=$NOTE"
  } >> "$GITHUB_OUTPUT"
  exit 0
}

echo "Spring Boot ($FRONT)"
actuelle=$(version_spring_boot)
if [ -z "$actuelle" ]; then
  echo "::error::Version de Spring Boot introuvable dans $FRONT."
  exit 1
fi
# Versions stables publiées sur Maven Central (sans M1, RC1…). Une version mineure à la fois.
if ! metadonnees=$(telecharger https://repo.maven.apache.org/maven2/org/springframework/boot/spring-boot/maven-metadata.xml); then
  sauter "Versions de Spring Boot indisponibles sur Maven Central"
else
  versions=$(echo "$metadonnees" | grep -oE '<version>[0-9]+\.[0-9]+\.[0-9]+</version>' | sed -E 's#</?version>##g' | sort -uV)
  mineure=$(echo "$actuelle" | cut -d. -f1,2)
  suivante=$( (echo "$versions" | cut -d. -f1,2; echo "$mineure") | sort -uV | grep -A1 -xF "$mineure" | sed -n 2p)
  echo "  Installé : $actuelle. Dernière version stable : $(echo "$versions" | tail -n 1)."
  if [ -n "$suivante" ]; then
    cible=$(echo "$versions" | grep -F "$suivante." | tail -n 1)
    proposer spring-boot "$actuelle" "$cible" "migration/spring-boot-$suivante" \
      "Met à jour Spring Boot de $actuelle à $cible" "$php_actuelle"
  fi
fi

echo "Laravel ($BACK)"
actuelle=$(version_laravel)
alertes="${RUNNER_TEMP:-/tmp}/alertes-laravel-framework.json"
if ! stables=$(composer show --all --format=json laravel/framework -d "$BACK" | jq -r '.versions[]'); then
  sauter "Versions de Laravel indisponibles sur Packagist"
elif ! telecharger "https://packagist.org/api/security-advisories/?packages[]=laravel/framework" > "$alertes"; then
  sauter "Alertes de sécurité de Laravel indisponibles sur Packagist"
else
  stables=$(echo "$stables" | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' | sed 's/^v//' | sort -V)
  derniere=$(echo "$stables" | tail -n 1)
  echo "  Installé : $actuelle. Dernière version stable : $derniere."
  # Version majeure suivante, une à la fois. Une majeure dont même la dernière version a une
  # alerte de sécurité (version plus maintenue) est sautée : Composer refuserait de l'installer.
  cible=""
  sautees=()
  for m in $(seq $((actuelle + 1)) "${derniere%%.*}"); do
    version=$(echo "$stables" | grep -E "^$m\." | tail -n 1)
    [ -n "$version" ] || continue
    if version_sure laravel/framework "$version"; then
      cible=$m
      break
    fi
    echo "  Laravel $m sautée : sa dernière version ($version) a des alertes de sécurité."
    sautees+=("$m")
  done
  if [ -n "$cible" ]; then
    if [ ${#sautees[@]} -gt 0 ]; then
      NOTE="Laravel ${sautees[*]} sautée(s) : même leur dernière version a des alertes de sécurité, Composer refuse de les installer. Les règles Rector couvrent toutes les versions intermédiaires."
    fi
    # PHP minimum de la version visée (^8.2 -> 8.2) : le bot monte PHP avec Laravel si besoin.
    php_min=$(composer show --all --format=json laravel/framework "v$cible.0.0" -d "$BACK" \
      | jq -r '.requires.php' | grep -oE '[0-9]+\.[0-9]+' | head -n 1)
    php=$php_actuelle
    plus_recente "$php_min" "$php" && php=$php_min
    proposer laravel "$actuelle" "$cible" "migration/laravel-$cible" \
      "Met à jour Laravel de $actuelle à $cible" "$php"
    NOTE=""
  else
    # PHP : seulement une fois Laravel à jour, une version mineure à la fois.
    echo "PHP ($BACK)"
    if ! publiees=$(cycles php); then
      sauter "Versions de PHP indisponibles sur endoflife.date"
    else
      publiees=$(echo "$publiees" | cut -d' ' -f1 | sort -V)
      suivante=$( (echo "$publiees"; echo "$php_actuelle") | sort -uV | grep -A1 -xF "$php_actuelle" | sed -n 2p)
      echo "  Utilisé : $php_actuelle. Dernière version : $(echo "$publiees" | tail -n 1)."
      if [ -n "$suivante" ]; then
        proposer php "$php_actuelle" "$suivante" "migration/php-$suivante" \
          "Met à jour PHP de $php_actuelle à $suivante" "$suivante"
      fi
    fi
  fi
fi

echo "Dépendances Composer ($BACK)"
# Mises à jour permises par les contraintes de composer.json (mineures et correctifs).
# Seules comptent les opérations sur le lock (« Lock file operations ») : sans vendor/,
# le dry-run liste aussi l'installation de tous les paquets depuis le lock, qui ne
# change rien au dépôt.
changements=$(composer update --dry-run --with-all-dependencies --no-interaction -d "$BACK" 2>&1 \
  | sed '/^Installing dependencies from lock file/q' \
  | grep -cE '^ *- (Upgrading|Downgrading|Locking|Removing) ' || true)
echo "  Paquets à mettre à jour : $changements."
if [ "$changements" -gt 0 ]; then
  proposer composer "" "" migration/composer "Met à jour les dépendances Composer" "$php_actuelle"
fi

for base in MYSQL MARIADB; do
  case $base in
    MYSQL) nom=MySQL; produit=mysql ;;
    MARIADB) nom=MariaDB; produit=mariadb ;;
  esac
  echo "$nom"
  actuelle=$(version_bdd "$base")
  if ! publiees=$(cycles "$produit"); then
    sauter "Versions de $nom indisponibles sur endoflife.date"
    continue
  fi
  lts=$(echo "$publiees" | awk '$3 == "true" { print $1; exit }')
  echo "  Vérifié : $actuelle. Dernière version LTS : $lts."
  if [ -n "$lts" ] && plus_recente "$lts" "$actuelle"; then
    proposer "$produit" "$actuelle" "$lts" "migration/$produit-$lts" \
      "Met à jour $nom de $actuelle à $lts" "$php_actuelle"
  fi
done

echo "Rien à migrer."
