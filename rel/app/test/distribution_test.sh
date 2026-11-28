#!/usr/bin/env bash
set -euo pipefail

app_dir=$(cd "$(dirname "$0")/.." && pwd)
source "$app_dir/distribution.sh"

fixture=$(mktemp -d "${TMPDIR:-/tmp}/jidoka-distribution-test.XXXXXX")
trap 'rm -rf "$fixture"' EXIT
tauri_dir="$fixture/tauri"
app="$tauri_dir/Jidoka.app"
release="$app/Contents/Resources/rel"
output="$fixture/output"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/seaweedfs" \
  "$release/erts-17.0/bin" "$release/releases" "$release/lib/sediment-1.0.0/priv/native"

printf '17.0 1.2.3\n' > "$release/releases/start_erl.data"
printf '[package]\nversion = "1.2.3"\n' > "$tauri_dir/Cargo.toml"
for binary in "$app/Contents/MacOS/jidoka-desktop" "$app/Contents/Resources/seaweedfs/weed" \
  "$release/erts-17.0/bin/beam.smp" "$release/lib/sediment-1.0.0/priv/native/libsediment_nif-fixture.so"; do
  printf 'arm64\n' > "$binary"
  chmod +x "$binary"
done

export JIDOKA_UPGRADE_REPOSITORY=fixture-owner/desktop
export JIDOKA_CODESIGN_IDENTITY='Developer ID Application: Fixture (TESTTEAMID)'
export JIDOKA_NOTARY_PROFILE=fixture-notary

# Replace every tool that would inspect, sign, or notarize release bytes.
plutil() {
  case "$2" in
    CFBundleShortVersionString) printf '1.2.3\n' ;;
    status) cat "$6" ;;
    *) return 1 ;;
  esac
}

lipo() {
  [[ "$1" == -verify_arch && $(cat "$3") == "$2" ]]
}

file() { printf 'Mach-O fixture\n'; }
codesign() { printf '%s\n' "$*" >> "$fixture/signing.log"; }
ditto() { cp -R "$1" "$2"; }
hdiutil() { printf 'disk image fixture\n' > "${@: -1}"; }

xcrun() {
  case "$1:$2" in
    notarytool:submit)
      printf '%s\n' "$@" > "$fixture/notary.log"
      printf '%s\n' "${FIXTURE_NOTARY_RESULT:-Accepted}"
      ;;
    stapler:staple | stapler:validate) test -f "$3" ;;
    *) return 1 ;;
  esac
}

spctl() { test -f "${@: -1}"; }

expect_failure() {
  local message=$1
  shift
  if ( "$@" ) > "$fixture/error" 2>&1; then
    printf 'Expected failure for %s\n' "$message" >&2
    exit 1
  fi
  grep -F "$message" "$fixture/error" > /dev/null
}

validate_distribution_inputs v1.2.3
expect_failure 'Use a stable release tag' validate_distribution_inputs v1.2.3-rc.1

validate_ad_hoc() {
  JIDOKA_CODESIGN_IDENTITY=- validate_distribution_inputs v1.2.3
}

expect_failure 'Developer ID Application identity' validate_ad_hoc
expect_failure 'must have the same version' package_distribution "$app" 1.2.4 arm64 "$output"
expect_failure 'Missing or incorrect architecture' package_distribution "$app" 1.2.3 x86_64 "$output"

FIXTURE_NOTARY_RESULT=Invalid
expect_failure 'did not accept' package_distribution "$app" 1.2.3 arm64 "$output"
test ! -e "$output/Jidoka-1.2.3-macos-arm64.dmg"
unset FIXTURE_NOTARY_RESULT

: > "$fixture/signing.log"
package_distribution "$app" 1.2.3 arm64 "$output"
test -f "$output/Jidoka-1.2.3-macos-arm64.dmg"
test "$(find "$output" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" = 0
grep -F -- '--entitlements' "$fixture/signing.log" > /dev/null
grep -Fx -- 'fixture-notary' "$fixture/notary.log" > /dev/null
expect_failure 'A package already exists' package_distribution "$app" 1.2.3 arm64 "$output"

JIDOKA_NOTARY_KEYCHAIN="$fixture/CI signing.keychain-db" \
  package_distribution "$app" 1.2.3 arm64 "$output/ci"
grep -Fx -- '--keychain' "$fixture/notary.log" > /dev/null
grep -Fx -- "$fixture/CI signing.keychain-db" "$fixture/notary.log" > /dev/null
printf 'Distribution fixtures passed.\n'
