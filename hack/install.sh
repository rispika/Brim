#!/bin/bash

set -o errexit
set -o pipefail

bold="\033[1m"
reset="\033[0m"

# must run on Apple Silicon
if [[ ! $(sysctl -n machdep.cpu.brand_string) =~ "Apple" ]]; then
  echo "This script must be run on Apple Silicon."
  exit 1
fi

# must have curl
if ! command -v curl >/dev/null; then
  echo "curl is required"
  exit 1
fi

if [[ "$1" == "--help" || "$1" == "-h" ]]; then
  echo "This script installs brim on your macOS."
  echo "Usage: $0 [-y]"
  echo "  -y: auto confirm"
  echo "Environment variables:"
  echo "  PREFIX: install location (default: /usr/local/bin)"
  echo "  VERSION: version to install (default: latest stable release)"
  exit 0
fi

# check -y
if [[ "$1" == "-y" ]]; then
  AUTO_CONFIRM=true
fi

confirm() {
  if [[ "$AUTO_CONFIRM" == "true" ]]; then
    return 0
  fi
  while true; do
    echo -n "$1 [y/n]: "
    read -r -n 1 REPLY
    case $REPLY in
    [yY])
      echo
      return 0
      ;;
    [nN])
      echo
      return 1
      ;;
    *) printf " is invalid. Press 'y' to continue; 'n' to exit. \n" ;;
    esac
  done
}

info() {
    echo -e "$(date +'%Y-%m-%d %H:%M:%S') \033[34m[INFO]\033[0m $*"
}

# If the full path to brim has Homebrew prefix ("/opt"), stop here.
if which brim 2>/dev/null | grep -q /opt; then
  echo "You have brim installed via Homebrew. Please use Homebrew to upgrade brim:"
  echo "  - brew update"
  echo "  - sudo brew services stop brim"
  echo "  - brew upgrade brim"
  echo "  - sudo brew services start brim"
  echo "If you want to use this script to install brim, please uninstall Homebrew-installed brim first by:"
  echo "  - sudo brew services stop brim"
  echo "  - brew uninstall brim"
  echo "  - sudo rm -rf /opt/homebrew/Cellar/brim"
  exit 1
fi

if [[ -z "$VERSION" ]]; then
  tarball_suffix="darwin-arm64.tar.gz"

  info "Querying latest brim release..."
  # jq is intentionally not used here because it is not available on macOS by default
  res=$(curl -fsSL https://api.github.com/repos/rispika/Brim/releases/latest)
  tarball_url=$(echo "$res" |
    grep -o "browser_download_url.*$tarball_suffix" |
    grep -o "https.*")
  version=$(echo "$res" | grep -o "tag_name.*" | grep -o "\"v.*\"")
  version=${version//\"/}
  info "Latest stable version is ${version}."
else
  version="$VERSION"
  tarball_url="https://github.com/rispika/Brim/releases/download/$version/brim-$version-darwin-arm64.tar.gz"
fi

launch_daemon="/Library/LaunchDaemons/dev.brim.daemon.plist"

# Uninstall old versions (if present)
if [[ -f "$launch_daemon" ]]; then
  echo "You have old versions of brim installed, which need to be uninstalled before installing the latest version. We will uninstall it for you now."
  confirm "Is this OK?" || exit 0
  info "Stopping old versions of brim..."
  sudo launchctl unload "$launch_daemon"
  sudo rm -f "$launch_daemon"
  old_brim_bin="$(which brim || true)"
  if [[ -f "$old_brim_bin" ]]; then
    info "Removing old versions of brim..."
    sudo rm -f "$old_brim_bin"
  fi
fi

if [[ -z "$PREFIX" ]]; then
  PREFIX="/usr/local/bin"
fi

echo -e "Will install brim ${bold}${version}${reset} to ${bold}$PREFIX${reset} (to change install location, set \$PREFIX environment variable)."
confirm "Ready to install?" || exit 0
info "Downloading brim ${version} from $tarball_url and installing to $PREFIX..."
sudo mkdir -p "$PREFIX"
curl -fsSL "$tarball_url" | sudo tar -xzC "$PREFIX" brim
sudo xattr -r -d com.apple.quarantine "$PREFIX/brim"

install_cmd="sudo $PREFIX/brim install --allow-non-root-access"
info "Installing brim..."
echo "- $install_cmd"
$install_cmd

info "Installation finished."
echo "Further instructions:"
echo '- If you see an alert says "brim cannot be opened because XXX", please go to System Preferences -> Security & Privacy -> General -> Open Anyway.'
echo -e "- Be sure to ${bold}disable${reset} macOS's optimized charging: Go to System Preferences -> Battery -> uncheck Optimized battery charging. Built-in charge limit also need to be disabled if you are on macOS 26.4 or later."
echo '- To set charge limit to 80%, run "brim limit 80".'
echo '- To see brim help: run "brim help".'
echo '- To see disable charge limit: run "brim disable".'
echo '- To uninstall: run "sudo brim uninstall" and follow the instructions.'
echo '- To upgrade: just run this script again when a new version is released.'
