#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

PROJECT_DIR="$(pwd)"
ARCHIVE_PATH="$PROJECT_DIR/build/SwissKnife.xcarchive"
ENTITLEMENTS="$PROJECT_DIR/build/swissknife_entitlements.plist"
STAGE_DIR="/private/tmp/swissknife_ipa_stage"

rm -rf Payload build DerivedData SwissKnife.ipa "$STAGE_DIR"
mkdir -p build "$STAGE_DIR/Payload"

cat << 'EOF' > "$ENTITLEMENTS"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>platform-application</key>
	<true/>
	<key>proc_info-allow</key>
	<true/>
	<key>com.apple.private.persona-mgmt</key>
	<true/>
	<key>com.apple.private.tcc.allow</key>
	<array>
		<string>kTCCServiceSystemPolicyAllFiles</string>
	</array>
	<key>com.apple.private.security.storage-exempt.heritable</key>
	<true/>
	<key>com.apple.private.security.storage.AppBundles</key>
	<true/>
	<key>com.apple.private.security.no-sandbox</key>
	<true/>
	<key>com.apple.springboard.CFUserNotification</key>
	<true/>
	<key>com.apple.springboard.launchapplications</key>
	<true/>
	<key>com.apple.security.network.client</key>
	<true/>
	<key>com.apple.security.application-groups</key>
	<array>
		<string>group.com.swissknife</string>
	</array>
	<key>com.apple.developer.kernel.extended-virtual-addressing</key>
	<true/>
	<key>com.apple.developer.kernel.increased-memory-limit</key>
	<true/>
</dict>
</plist>
EOF

plutil -lint "$ENTITLEMENTS"

xcodebuild \
  -project "Swiss Knife.xcodeproj" \
  -scheme "Swiss Knife" \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$ARCHIVE_PATH" \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGN_ENTITLEMENTS="$ENTITLEMENTS" \
  archive

# Подпись и упаковку делаем в /private/tmp: Finder/FileProvider не трогает эту папку
# и не возвращает com.apple.FinderInfo, из-за которого codesign падает с
# "resource fork, Finder information, or similar detritus not allowed".
APP_PATH="$STAGE_DIR/Payload/Swiss Knife.app"
cp -R "$ARCHIVE_PATH/Products/Applications/Swiss Knife.app" "$STAGE_DIR/Payload/"

xattr -cr "$STAGE_DIR/Payload"
find "$STAGE_DIR/Payload" -name ".DS_Store" -delete
find "$STAGE_DIR/Payload" -name "._*" -delete

# Bundle original SpringBoard materials so MacDirtyCow tweaks can be reverted.
if [ -d "$PROJECT_DIR/OverwriteFiles" ]; then
  rm -rf "$APP_PATH/OverwriteFiles"
  cp -R "$PROJECT_DIR/OverwriteFiles" "$APP_PATH/OverwriteFiles"
  xattr -cr "$APP_PATH/OverwriteFiles"
fi

# Bundle the Dopamine runtime (libjailbreak / XPF / ChOma + exploit frameworks).
# The exploit frameworks look for libjailbreak.dylib next to the main binary.
RUNTIME_SRC="$PROJECT_DIR/DopamineRuntime"
if [ -d "$RUNTIME_SRC" ]; then
  cp "$RUNTIME_SRC/libchoma.dylib" "$RUNTIME_SRC/libjailbreak.dylib" "$RUNTIME_SRC/libxpf.dylib" "$APP_PATH/"
  cp -R "$RUNTIME_SRC"/Frameworks/*.framework "$APP_PATH/Frameworks/"
  xattr -cr "$APP_PATH/Frameworks" "$APP_PATH/libchoma.dylib" "$APP_PATH/libjailbreak.dylib" "$APP_PATH/libxpf.dylib"
  find "$APP_PATH/Frameworks" -name ".DS_Store" -delete
  find "$APP_PATH/Frameworks" -name "._*" -delete
  for f in "$APP_PATH/libchoma.dylib" "$APP_PATH/libjailbreak.dylib" "$APP_PATH/libxpf.dylib"; do
    codesign -f -s - "$f"
  done
  for fw in "$APP_PATH"/Frameworks/*.framework; do
    [ -d "$fw" ] || continue
    codesign -f -s - "$fw"
  done
fi

codesign -f -s - --entitlements "$ENTITLEMENTS" "$APP_PATH/Frameworks/libgrabkernel2.dylib"
codesign -f -s - --entitlements "$ENTITLEMENTS" "$APP_PATH/Frameworks/libxpf.dylib"
codesign -f -s - --entitlements "$ENTITLEMENTS" "$APP_PATH"

(cd "$STAGE_DIR" && zip -qry SwissKnife.ipa Payload)
cp "$STAGE_DIR/SwissKnife.ipa" "$PROJECT_DIR/SwissKnife.ipa"

ls -lh "$PROJECT_DIR/SwissKnife.ipa"
