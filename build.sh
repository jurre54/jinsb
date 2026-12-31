#!/bin/zsh
# build.sh - builds the app (arm64e) for the test devices; prints only errors and the result line
cd "$(dirname "$0")"
tools/make_source.py source --inline jinsb/default_source.json >/dev/null || exit 1

mkdir -p build

# Preserve the full Xcode output for CI diagnostics and propagate xcodebuild
# failures through the formatter pipeline.
set -o pipefail
xcodebuild_log="$PWD/build/xcodebuild.log"

xcodebuild \
  -project jinsb.xcodeproj \
  -scheme jinsb \
  -configuration Debug \
  -sdk iphoneos \
  -arch arm64e \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="Config/jinsb.entitlements" \
  archive \
  -archivePath "$PWD/build/jinsb.xcarchive" 2>&1 | tee "$xcodebuild_log" | xcpretty

APP_PATH="$PWD/build/jinsb.xcarchive/Products/Applications/jinsb.app"
if [ ! -d "$APP_PATH" ]; then
  echo "Missing app at $APP_PATH"
  exit 1
fi
rm -rf "$PWD/build/Payload"
mkdir -p "$PWD/build/Payload"
cp -R "$APP_PATH" "$PWD/build/Payload/"

plutil -replace UIFileSharingEnabled -bool YES "$PWD/build/Payload/jinsb.app/Info.plist"

if ! command -v ldid >/dev/null 2>&1; then
  echo "ERROR: ldid not installed. Install with: brew install ldid" >&2
  exit 1
fi
ldid -SConfig/jinsb.entitlements "$PWD/build/Payload/jinsb.app/jinsb"
(cd "$PWD/build" && /usr/bin/zip -qry jinsb.ipa Payload)

echo
echo "build successful!"
echo "ipa at: build/jinsb.ipa"
exit 0
