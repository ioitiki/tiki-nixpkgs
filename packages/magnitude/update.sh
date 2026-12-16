#!/usr/bin/env nix
#!nix shell nixpkgs#bash nixpkgs#cacert nixpkgs#coreutils nixpkgs#curl nixpkgs#gnused nixpkgs#jq nixpkgs#nix --command bash
# shellcheck shell=bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FLAKE_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
PACKAGE_NIX="$SCRIPT_DIR/package.nix"

release=$(curl -fsSL https://api.github.com/repos/magnitudedev/magnitude/releases/latest)
tag=$(jq -er '.tag_name' <<<"$release")
if [[ ! "$tag" =~ ^@magnitudedev/cli@([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
  echo "ERROR: unrecognized Magnitude release tag: $tag" >&2
  exit 1
fi
version=${BASH_REMATCH[1]}
encoded_tag="%40magnitudedev/cli%40${version}"
base_url="https://github.com/magnitudedev/magnitude/releases/download/$encoded_tag"

manifest=$(curl -fsSL "$base_url/magnitude-release.json")
manifest_version=$(jq -er '.version' <<<"$manifest")
acn_revision=$(jq -er '.acnRevision' <<<"$manifest")
if [[ "$manifest_version" != "$version" ]]; then
  echo "ERROR: manifest version ($manifest_version) != release tag version ($version)" >&2
  exit 1
fi

declare -A deb_ids=(
  [x86_64-linux]="desktop-linux-x64-gnu-deb"
  [aarch64-linux]="desktop-linux-arm64-gnu-deb"
)
declare -A icn_ids=(
  [x86_64-linux]="icn-base-linux-x64-gnu"
  [aarch64-linux]="icn-base-linux-arm64-gnu"
)

declare -A deb_hashes=()
declare -A icn_hashes=()
declare -A native_builds=()

for system in x86_64-linux aarch64-linux; do
  deb_artifact=$(jq -ce --arg id "${deb_ids[$system]}" '.artifacts[] | select(.id == $id)' <<<"$manifest")
  deb_filename=$(jq -er '.filename' <<<"$deb_artifact")
  deb_sha256=$(jq -er '.sha256' <<<"$deb_artifact")
  deb_sri=$(nix hash convert --hash-algo sha256 --to sri "$deb_sha256")
  nix store prefetch-file --json --name "$deb_filename" --expected-hash "$deb_sri" "$base_url/$deb_filename" >/dev/null
  deb_hashes[$system]=$deb_sri

  icn_artifact=$(jq -ce --arg id "${icn_ids[$system]}" '.artifacts[] | select(.id == $id)' <<<"$manifest")
  icn_filename=$(jq -er '.filename' <<<"$icn_artifact")
  icn_sha256=$(jq -er '.sha256' <<<"$icn_artifact")
  icn_native_build=$(jq -er '.nativeBuild' <<<"$icn_artifact")
  icn_sri=$(nix hash convert --hash-algo sha256 --to sri "$icn_sha256")
  nix store prefetch-file --json --name "$icn_filename" --expected-hash "$icn_sri" "$base_url/$icn_filename" >/dev/null
  icn_hashes[$system]=$icn_sri
  native_builds[$system]=$icn_native_build
done

updated=$(mktemp "$SCRIPT_DIR/.package.nix.XXXXXX")
trap 'rm -f "$updated"' EXIT
cp --preserve=mode "$PACKAGE_NIX" "$updated"

sed -i -E "s|^  version = \"[^\"]+\";|  version = \"$version\";|" "$updated"
sed -i -E "s|^  acnRevision = \"[^\"]+\";|  acnRevision = \"$acn_revision\";|" "$updated"
for system in x86_64-linux aarch64-linux; do
  sed -i -E \
    "s|^(      debHash = \")[^\"]+(\"; # update-script: deb $system)$|\1${deb_hashes[$system]}\2|" \
    "$updated"
  sed -i -E \
    "s|^(      icnHash = \")[^\"]+(\"; # update-script: icn $system)$|\1${icn_hashes[$system]}\2|" \
    "$updated"
  sed -i -E \
    "s|^(      icnNativeBuild = \")[^\"]+(\"; # update-script: nativeBuild $system)$|\1${native_builds[$system]}\2|" \
    "$updated"
done

if cmp -s "$PACKAGE_NIX" "$updated"; then
  echo "Magnitude is already at $version (revision $acn_revision) with verified release artifacts."
else
  mv "$updated" "$PACKAGE_NIX"
  echo "Updated Magnitude to $version (revision $acn_revision)."
fi

nix build "$FLAKE_DIR#magnitude" --no-link --accept-flake-config --print-out-paths
