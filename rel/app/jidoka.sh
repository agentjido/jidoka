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
  built_app="$tauri_dir/target/release/bundle/macos/Jidoka.app"
  command_name="${1:-push}"

  case "$command_name" in
    build)
      build_app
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
      export MIX_ENV=dev
      export MIX_TARGET=desktop
      export JIDOKA_DESKTOP_PORT=${JIDOKA_DESKTOP_PORT:-32124}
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
  require_command mix

  export MIX_ENV=prod
  export MIX_TARGET=desktop

  cd "$project_dir"
  mix deps.get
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
    --config '{"bundle":{"resources":{"rel-darwin":"rel"}}}'

  signing_identity=${JIDOKA_CODESIGN_IDENTITY:--}
  codesign --force --deep --sign "$signing_identity" "$built_app"
  codesign --verify --deep --strict "$built_app"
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
  echo "Usage: rel/app/jidoka.sh {build|app|push|dev}" >&2
}

main "$@"
