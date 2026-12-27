#!/usr/bin/env nix-shell
#!nix-shell -i bash -p curl jq perl

set -euo pipefail

product_url='https://redstone-launcher.mojang.com/release/v2/products/launcher/75c4b4bddedcc2b1b10af1a720b8dc7a9a18c8d4/linux.json'
package_file="$(dirname "$(readlink -f "$0")")/package.nix"
package_dir="$(dirname "$package_file")"
backup_file=
log_file=

cleanup() {
  status=$?
  if [[ -n "$backup_file" && -e "$backup_file" ]]; then
    if (( status != 0 )); then
      cp "$backup_file" "$package_file"
      echo "minecraft: update failed; restored package.nix" >&2
    fi
    rm -f "$backup_file"
  fi
  if [[ -n "$log_file" ]]; then
    rm -f "$log_file"
  fi
}
trap cleanup EXIT

metadata=$(curl -fsSL "$product_url")

bootstrap_version=$(jq -r '.bootstrap.version.name' <<< "$metadata")
bootstrap_manifest_url=$(jq -r '.bootstrap.manifest.url' <<< "$metadata")
bootstrap_url=$(curl -fsSL "$bootstrap_manifest_url" | jq -r '.files["minecraft-launcher"].downloads.raw.url')

core_entry=$(jq -r '
  to_entries[]
  | select(.key | test("^core"))
  | [.value.version.name, .key, .value.manifest.url] | @tsv
' <<< "$metadata" | sort -V | tail -n 1)
IFS=$'\t' read -r core_version core_key core_manifest_url <<< "$core_entry"

current_core_version=$(perl -ne 'print $1 if /^\s*coreVersion = "([^"]*)";/' "$package_file")
current_core_manifest_url=$(perl -0ne 'print $1 if /(https:\/\/redstone-launcher\.mojang\.com\/release\/v2\/packages\/[0-9a-f]+\/manifest\.json)/' "$package_file")
current_core_hash=$(perl -ne 'print $1 if /^\s*outputHash = "([^"]*)";/' "$package_file")
current_bootstrap_url=$(perl -0ne 'print $1 if /bootstrapSrc = fetchurl \{\s*url = "([^"]*)";/' "$package_file")

if [[ "$core_version" == "$current_core_version" &&
      "$core_manifest_url" == "$current_core_manifest_url" &&
      -n "$current_core_hash" &&
      "$bootstrap_url" == "$current_bootstrap_url" ]]; then
  echo "minecraft: already at core $core_version / bootstrap $bootstrap_version"
  exit 0
fi

backup_file=$(mktemp "$package_dir/.package.nix.XXXXXX")
cp "$package_file" "$backup_file"

if [[ "$core_version" != "$current_core_version" ||
      "$core_manifest_url" != "$current_core_manifest_url" ||
      -z "$current_core_hash" ]]; then
  echo "Updating core to $core_version ($core_key)"
  CORE_VERSION="$core_version" CORE_MANIFEST_URL="$core_manifest_url" \
    perl -0pi -e '
      s/coreVersion = "[^"]*";/coreVersion = "$ENV{CORE_VERSION}";/;
      s|https://redstone-launcher\.mojang\.com/release/v2/packages/[0-9a-f]+/manifest\.json|$ENV{CORE_MANIFEST_URL}|;
      s/outputHash = (?:lib\.fakeSha256|"[^"]*");/outputHash = lib.fakeSha256;/;
    ' "$package_file"

  log_file=$(mktemp "$package_dir/.update-log.XXXXXX")
  set +e
  nix build --no-link "path:$package_dir#minecraft-launcher-core" \
    > /dev/null 2> "$log_file"
  set -e
  new_core_sri=$(sed -n 's/.*got:[[:space:]]*\(sha256-[A-Za-z0-9+/=]*\).*/\1/p' "$log_file" | tail -n 1)
  if [[ -z "$new_core_sri" ]]; then
    cat "$log_file" >&2
    echo "minecraft: failed to determine new core hash" >&2
    exit 1
  fi
  core_hash=$(nix hash convert --from sri --to nix32 "$new_core_sri")
  CORE_HASH="$core_hash" perl -0pi -e 's/outputHash = lib\.fakeSha256;/outputHash = "$ENV{CORE_HASH}";/' "$package_file"
fi

if [[ "$bootstrap_url" != "$current_bootstrap_url" ]]; then
  echo "Updating bootstrap to $bootstrap_version"
  bootstrap_sri=$(nix store prefetch-file --json --hash-type sha256 "$bootstrap_url" | jq -r '.hash')
  bootstrap_hash=$(nix hash convert --from sri --to nix32 "$bootstrap_sri")
  BOOTSTRAP_URL="$bootstrap_url" BOOTSTRAP_HASH="$bootstrap_hash" \
    perl -0pi -e '
      s{(bootstrapSrc = fetchurl \{\s*url = ")[^"]*(";\s*sha256 = ")[^"]*(";)}{$1 . $ENV{BOOTSTRAP_URL} . $2 . $ENV{BOOTSTRAP_HASH} . $3}ge;
    ' "$package_file"
fi

echo "minecraft: updated to core $core_version / bootstrap $bootstrap_version"

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "previous=$current_core_version"
    echo "version=$core_version"
    echo "manifest=$core_manifest_url"
    echo "bootstrap=$bootstrap_version"
  } >> "$GITHUB_OUTPUT"
fi
