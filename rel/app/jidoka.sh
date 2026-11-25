#!/usr/bin/env bash
set -euo pipefail

main() {
  if [ "$(uname -s)" != "Darwin" ]; then
    echo "The Jidoka Desktop app currently supports macOS only." >&2
    exit 1
  fi

  script_dir="$(cd "$(dirname "$0")" && pwd -P)"
  project_dir="$(cd "$script_dir/../.." && pwd -P)"
  tauri_dir="$script_dir/src-tauri"
  release_dir="$tauri_dir/rel-darwin"
  seaweed_dir="$tauri_dir/seaweedfs"
  seaweed_cache="$tauri_dir/.cache/seaweedfs"
  seaweed_version=4.51
  built_app="$tauri_dir/target/release/bundle/macos/Jidoka.app"
  command_name="${1:-push}"

  case "$command_name" in
    build)
      build_app
      ;;
    package)
      if [ "$#" -ne 2 ]; then
        usage
        exit 1
      fi
      # shellcheck source=distribution.sh
      source "$script_dir/distribution.sh"
      validate_distribution_inputs "$2"
      for tool in plutil lipo file codesign ditto hdiutil xcrun spctl; do
        require_command "$tool"
      done
      build_app distribution
      package_distribution "$built_app" "${2#v}" "$(uname -m)" "$tauri_dir/target/release/bundle/dmg"
      ;;
    app)
      build_app
      open "$built_app"
      ;;
    push)
      build_app
      install_app
      ;;
    dev)
      install_seaweedfs
      export MIX_ENV=dev
      export MIX_TARGET=desktop
      export JIDOKA_DESKTOP_PORT=${JIDOKA_DESKTOP_PORT:-32124}
      export SEAWEEDFS_BINARY="$seaweed_dir/weed"
      cd "$script_dir"
      cargo tauri dev
      ;;
    *)
      usage
      exit 1
      ;;
  esac
}

build_app() {
  require_command cargo
  require_command curl
  require_command mix
  require_command shasum

  install_seaweedfs

  export MIX_ENV=prod
  export MIX_TARGET=desktop

  cd "$project_dir"
  mix deps.get
  mix compile
  mix assets.deploy

  if [ "$release_dir" != "$tauri_dir/rel-darwin" ]; then
    echo "Refusing to clean unexpected release directory: $release_dir" >&2
    exit 1
  fi

  rm -rf "$release_dir"
  mix release jidoka_desktop --overwrite --path "$release_dir"

  cd "$script_dir"
  cargo tauri build \
    --bundles app \
    --config '{"bundle":{"resources":{"rel-darwin":"rel","seaweedfs":"seaweedfs"}}}'

  if [ "${1:-local}" = local ]; then
    signing_identity=${JIDOKA_CODESIGN_IDENTITY:--}
    codesign --force --deep --sign "$signing_identity" "$built_app"
    codesign --verify --deep --strict "$built_app"
  fi
}

install_seaweedfs() {
  mkdir -p "$seaweed_dir" "$seaweed_cache"

  if [ -n "${SEAWEEDFS_BINARY:-}" ]; then
    if [ ! -x "$SEAWEEDFS_BINARY" ]; then
      echo "SEAWEEDFS_BINARY is not executable: $SEAWEEDFS_BINARY" >&2
      exit 1
    fi

    install -m 0755 "$SEAWEEDFS_BINARY" "$seaweed_dir/weed"
    return
  fi

  case "$(uname -m)" in
    arm64)
      asset=darwin_arm64.tar.gz
      expected_sha256=80000b9ee9129194740d5a766851a536ab8b14c46d18895399fc4bbef2d53c8d
      ;;
    x86_64)
      asset=darwin_amd64.tar.gz
      expected_sha256=f2ce536d8356c6f00fe0618bb45632e0ab2f267647f74462adfac10a7d60e86f
      ;;
    *)
      echo "Unsupported macOS architecture for SeaweedFS: $(uname -m)" >&2
      exit 1
      ;;
  esac

  archive="$seaweed_cache/$seaweed_version-$asset"
  if [ ! -f "$archive" ]; then
    download="$archive.download.$$"
    curl --fail --location --output "$download" \
      "https://github.com/seaweedfs/seaweedfs/releases/download/$seaweed_version/$asset"
    mv "$download" "$archive"
  fi

  actual_sha256=$(shasum -a 256 "$archive" | awk '{print $1}')
  if [ "$actual_sha256" != "$expected_sha256" ]; then
    rm "$archive"
    echo "SeaweedFS archive checksum failed. Run the build again to download it." >&2
    exit 1
  fi

  extract_dir=$(mktemp -d "${TMPDIR:-/tmp}/jidoka-seaweedfs.XXXXXX")
  tar -xzf "$archive" -C "$extract_dir"

  if [ ! -x "$extract_dir/weed" ]; then
    rm -rf "$extract_dir"
    echo "The SeaweedFS archive does not contain the weed executable." >&2
    exit 1
  fi

  install -m 0755 "$extract_dir/weed" "$seaweed_dir/weed"
  rm -rf "$extract_dir"
}

install_app() {
  install_dir=${JIDOKA_INSTALL_DIR:-"$HOME/Applications"}
  destination="$install_dir/Jidoka.app"
  staging="$install_dir/.Jidoka.app.staging.$$"
  previous="$install_dir/.Jidoka.app.previous.$$"

  mkdir -p "$install_dir"
  stop_installed_app
  trap 'rm -rf "$staging"' EXIT
  ditto "$built_app" "$staging"

  if [ -e "$destination" ]; then
    mv "$destination" "$previous"
  fi

  if ! mv "$staging" "$destination"; then
    if [ -e "$previous" ]; then
      mv "$previous" "$destination"
    fi
    exit 1
  fi

  rm -rf "$previous"
  trap - EXIT

  lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  "$lsregister" -f "$destination"
  open "$destination"
  echo "Installed $destination"
}

stop_installed_app() {
  menu_command="$destination/Contents/MacOS/jidoka-desktop"
  service_command="/bin/sh $destination/Contents/Resources/rel/bin/desktop"

  osascript -e 'tell application "Jidoka" to quit' >/dev/null 2>&1 || true

  if ! wait_for_process_exit "$menu_command"; then
    while IFS= read -r pid; do
      [ -n "$pid" ] && kill -TERM "$pid"
    done < <(exact_process_ids "$menu_command")

    wait_for_process_exit "$menu_command" || true
  fi

  if ! wait_for_process_exit "$service_command"; then
    while IFS= read -r pid; do
      if [ -n "$pid" ]; then
        pgid=$(ps -p "$pid" -o pgid= | tr -d ' ')
        [ -n "$pgid" ] && kill -TERM -- "-$pgid"
      fi
    done < <(exact_process_ids "$service_command")

    wait_for_process_exit "$service_command" || true
  fi

  if process_is_running "$menu_command" || process_is_running "$service_command"; then
    echo "Jidoka did not stop. Quit it from the menu bar and run push again." >&2
    exit 1
  fi
}

wait_for_process_exit() {
  command="$1"

  for _ in {1..50}; do
    if ! process_is_running "$command"; then
      return 0
    fi

    sleep 0.1
  done

  return 1
}

process_is_running() {
  [ -n "$(exact_process_ids "$1")" ]
}

exact_process_ids() {
  expected="$1"

  ps -ax -o pid=,command= | while read -r pid command; do
    if [ "$command" = "$expected" ]; then
      printf '%s\n' "$pid"
    fi
  done
}

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Required command not found: $1" >&2
    exit 1
  fi
}

usage() {
  echo "Usage: rel/app/jidoka.sh {build|app|push|dev|package vX.Y.Z}" >&2
}

main "$@"
