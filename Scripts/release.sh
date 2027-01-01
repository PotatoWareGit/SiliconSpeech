#!/bin/bash
# Builds dist/SiliconSpeech.zip for a GitHub release.
set -euo pipefail
cd "$(dirname "$0")/.."

# MLX compiles the paths of its source files into the app. Building here keeps your home folder
# out of a public download.
export BUILD_DIR=/tmp/SiliconSpeech-release
Scripts/build.sh

app=dist/SiliconSpeech.app
if LC_ALL=C grep -rqaF "$HOME" "$app"; then
  echo "The app contains paths from your home folder." >&2
  exit 1
fi
rm -f dist/SiliconSpeech.zip
ditto -c -k --keepParent "$app" dist/SiliconSpeech.zip
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
echo "Version $version: dist/SiliconSpeech.zip"
shasum -a 256 dist/SiliconSpeech.zip
