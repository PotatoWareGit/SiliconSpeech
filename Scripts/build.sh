#!/bin/bash
# Builds SiliconSpeech.app into dist/. Pass --install to put it in /Applications and open it.
set -euo pipefail
cd "$(dirname "$0")/.."

# With a certificate named "SiliconSpeech Dev" in the keychain, macOS keeps the app's
# permissions between builds. Without one the app is signed ad hoc. See Scripts/make-certificate.sh.
identity="-"
if security find-certificate -c "SiliconSpeech Dev" >/dev/null 2>&1; then identity="SiliconSpeech Dev"; fi

build=${BUILD_DIR:-build}

command -v xcodegen >/dev/null && xcodegen generate --quiet
xcodebuild -project SiliconSpeech.xcodeproj -scheme SiliconSpeech -configuration Release \
  -destination 'platform=macOS,arch=arm64' -xcconfig Config/MLX.xcconfig -derivedDataPath "$build" \
  -quiet build

app=$build/Build/Products/Release/SiliconSpeech.app
mkdir -p dist
rm -rf dist/SiliconSpeech.app
ditto "$app" dist/SiliconSpeech.app
# The debug symbols stay in the build folder. Here they would only add size and local paths.
strip -S dist/SiliconSpeech.app/Contents/MacOS/SiliconSpeech
codesign --force --deep --options runtime --entitlements Resources/SiliconSpeech.entitlements \
  --sign "$identity" dist/SiliconSpeech.app
codesign --verify --strict dist/SiliconSpeech.app
echo "Built dist/SiliconSpeech.app (signed: $identity)"

if [[ "${1:-}" == "--install" ]]; then
  osascript -e 'quit app "SiliconSpeech"' >/dev/null 2>&1 || true
  while pgrep -f /Applications/SiliconSpeech.app >/dev/null; do sleep 0.2; done
  rm -rf /Applications/SiliconSpeech.app
  ditto dist/SiliconSpeech.app /Applications/SiliconSpeech.app
  open /Applications/SiliconSpeech.app
fi
