# Sourced by jidoka.sh for Developer ID distribution.

validate_distribution_inputs() {
  local tag=$1
  local stable_version='^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
  local repository='^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_][A-Za-z0-9_.-]*$'

  [[ "$tag" =~ $stable_version ]] ||
    distribution_error "Use a stable release tag such as v1.2.3."
  [[ ${JIDOKA_UPGRADE_REPOSITORY:-} =~ $repository ]] ||
    distribution_error "Set JIDOKA_UPGRADE_REPOSITORY to the public GitHub owner/repo."
  [[ ${JIDOKA_CODESIGN_IDENTITY:-} == "Developer ID Application: "* ]] ||
    distribution_error "Set JIDOKA_CODESIGN_IDENTITY to a Developer ID Application identity."
  [[ -n ${JIDOKA_NOTARY_PROFILE:-} ]] ||
    distribution_error "Set JIDOKA_NOTARY_PROFILE to a notarytool Keychain profile."
}

package_distribution() (
  local app=$1 version=$2 arch=$3 output=$4
  local contents="$app/Contents"
  local rel="$app/Contents/Resources/rel"
  local destination="$output/Jidoka-$version-macos-$arch.dmg"
  local app_version erts_version release_version beam cargo_version sediment binary staging image result

  app_version=$(plutil -extract CFBundleShortVersionString raw -o - "$contents/Info.plist")
  cargo_version=$(awk -F '"' '/^version = "/ {print $2; exit}' "$tauri_dir/Cargo.toml")
  read -r erts_version release_version < <(cat "$rel/releases/start_erl.data"; printf '\n')

  if [[ "$app_version" != "$version" || "$release_version" != "$version" || "$cargo_version" != "$version" ]]; then
    distribution_error "The Mix release, Cargo package, app bundle, and tag must have the same version."
  fi

  [[ "$arch" == arm64 || "$arch" == x86_64 ]] ||
    distribution_error "The release architecture must be arm64 or x86_64."
  beam="$rel/erts-$erts_version/bin/beam.smp"
  shopt -s nullglob
  sediment=("$rel"/lib/sediment-*/priv/native/libsediment_nif*.so)
  [[ ${#sediment[@]} -eq 1 ]] ||
    distribution_error "The app bundle must contain one Sediment NIF."

  for binary in "$contents/MacOS/jidoka-desktop" "$beam" "$contents/Resources/seaweedfs/weed" "${sediment[@]}"; do
    [[ -f "$binary" ]] && lipo -verify_arch "$arch" "$binary" ||
      distribution_error "Missing or incorrect architecture ($arch): $binary"
  done

  mkdir -p "$output"
  [[ ! -e "$destination" ]] ||
    distribution_error "A package already exists at $destination."
  staging=$(mktemp -d "$output/.jidoka-package.XXXXXX")
  trap 'rm -rf "$staging"' EXIT
  image="$staging/Jidoka.dmg"

  # Tauri places this native code in Resources. Sign it before the app bundle.
  while IFS= read -r -d '' binary; do
    if [[ $(file -b "$binary") == *Mach-O* ]]; then
      lipo -verify_arch "$arch" "$binary" ||
        distribution_error "Incorrect architecture ($arch): $binary"
      if [[ "$binary" == "$beam" ]]; then
        codesign --force --timestamp --options runtime --sign "$JIDOKA_CODESIGN_IDENTITY" \
          --entitlements "$tauri_dir/Beam.entitlements" "$binary"
      else
        codesign --force --timestamp --options runtime --sign "$JIDOKA_CODESIGN_IDENTITY" "$binary"
      fi
    fi
  done < <(find "$contents/Resources" -type f \( -perm -100 -o -name '*.so' -o -name '*.dylib' \) -print0)

  codesign --force --timestamp --options runtime --sign "$JIDOKA_CODESIGN_IDENTITY" "$app"
  codesign --verify --deep --strict "$app"

  mkdir "$staging/volume"
  ditto "$app" "$staging/volume/Jidoka.app"
  ln -s /Applications "$staging/volume/Applications"
  hdiutil create -volname Jidoka -srcfolder "$staging/volume" -format UDZO "$image"
  codesign --timestamp --sign "$JIDOKA_CODESIGN_IDENTITY" --identifier dev.jido.Jidoka.disk-image "$image"

  local -a notary_credentials=(--keychain-profile "$JIDOKA_NOTARY_PROFILE")
  if [[ -n ${JIDOKA_NOTARY_KEYCHAIN:-} ]]; then
    notary_credentials+=(--keychain "$JIDOKA_NOTARY_KEYCHAIN")
  fi
  xcrun notarytool submit "$image" "${notary_credentials[@]}" \
    --wait --output-format json > "$staging/notary.json"
  result=$(plutil -extract status raw -o - "$staging/notary.json")
  [[ "$result" == Accepted ]] ||
    distribution_error "Apple did not accept the disk image for notarization."
  xcrun stapler staple "$image"
  xcrun stapler validate "$image"
  codesign --verify --strict "$image"
  spctl --assess --type open --context context:primary-signature "$image"

  ln "$image" "$destination"
  printf 'Verified package %s\n' "$destination"
)

distribution_error() {
  printf '%s\n' "$1" >&2
  exit 1
}
