#!/usr/bin/env nix
#!nix shell nixpkgs#bash nixpkgs#cacert nixpkgs#coreutils nixpkgs#curl nixpkgs#gnused nixpkgs#nix --command bash
# shellcheck shell=bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLAKE_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
PACKAGE_NIX="$SCRIPT_DIR/package.nix"
BASE_URL="https://rs.jlcone.com/static/APP/app_version"

metadata="$(curl -fsSL "$BASE_URL/latest-linux.yml")"

version="$(sed -nE '0,/^version: /s/^version: ([^[:space:]]+)[[:space:]]*$/\1/p' <<<"$metadata")"
path="$(sed -nE '0,/^path: /s/^path: ([^[:space:]]+)[[:space:]]*$/\1/p' <<<"$metadata")"
sha512="$(sed -nE '0,/^sha512: /s/^sha512: ([^[:space:]]+)[[:space:]]*$/\1/p' <<<"$metadata")"

if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z]+)*$ ]] || \
   [[ "$path" != "jlcone-${version}.AppImage" ]] || \
   [[ -z "$sha512" ]]; then
  echo "ERROR: Invalid metadata in $BASE_URL/latest-linux.yml" >&2
  exit 1
fi

hash="sha512-${sha512}"
url="${BASE_URL}/${path}"

nix store prefetch-file --json --hash-type sha512 --name "$path" --expected-hash "$hash" "$url" >/dev/null

updated="$(mktemp "$SCRIPT_DIR/.package.nix.XXXXXX")"
trap 'rm -f "$updated"' EXIT
cp --preserve=mode "$PACKAGE_NIX" "$updated"
sed -i -E \
  -e "s|^  version = \"[^\"]+\";|  version = \"$version\";|" \
  -e "s|^    hash = \"[^\"]+\";|    hash = \"$hash\";|" \
  "$updated"

if cmp -s "$PACKAGE_NIX" "$updated"; then
  echo "jlcone is already at $version with verified AppImage."
else
  mv "$updated" "$PACKAGE_NIX"
  echo "Updated jlcone to $version."
fi

nix build "$FLAKE_DIR#jlcone" --no-link --accept-flake-config --print-out-paths
