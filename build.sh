#!/bin/bash
# Repeatable build for Photo Triage. Needs only the Xcode Command Line Tools.
#   ./build.sh            build universal app, run self-test, package ZIP
#   ./build.sh --ui-test  additionally run the scripted UI check (opens windows briefly)
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"

APP_NAME="Photo Triage"
EXE_NAME="PhotoTriage"
BUNDLE_ID="local.phototriage.app"
VERSION="1.0"
MIN_OS="12.0"
BUILD="$ROOT/build"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
SDK="$(xcrun --show-sdk-path)"
RUN_UI_TEST=0
[ "${1:-}" = "--ui-test" ] && RUN_UI_TEST=1

echo "== Photo Triage build =="
echo "Swift: $(swiftc --version 2>&1 | head -1)"
echo "SDK:   $SDK ($(xcrun --show-sdk-version))"

rm -rf "$BUILD" "$DIST" "$ROOT/.test-work"
mkdir -p "$BUILD" "$DIST"

SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find "$ROOT/Sources" -name '*.swift' | LC_ALL=C sort)

# --- compile each architecture, then merge -------------------------------------------------
BUILT=()
for ARCH in arm64 x86_64; do
  echo "-- compiling $ARCH (macOS $MIN_OS+)"
  mkdir -p "$BUILD/$ARCH"
  if swiftc -O -whole-module-optimization \
      -target "$ARCH-apple-macos$MIN_OS" -sdk "$SDK" \
      -module-name "$EXE_NAME" \
      "${SOURCES[@]}" -o "$BUILD/$ARCH/$EXE_NAME"; then
    BUILT+=("$BUILD/$ARCH/$EXE_NAME")
  else
    echo "!! $ARCH slice failed to compile; continuing without it"
  fi
done
[ "${#BUILT[@]}" -gt 0 ] || { echo "No architecture compiled."; exit 1; }

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [ "${#BUILT[@]}" -gt 1 ]; then
  lipo -create "${BUILT[@]}" -output "$APP/Contents/MacOS/$EXE_NAME"
else
  cp "${BUILT[0]}" "$APP/Contents/MacOS/$EXE_NAME"
fi
chmod 755 "$APP/Contents/MacOS/$EXE_NAME"

# --- icon (generated at build time; the app still builds if this step fails) -----------------
ICON_KEY=""
if swiftc -O -sdk "$SDK" "$ROOT/Tools/make-icon.swift" -o "$BUILD/make-icon" 2>"$BUILD/icon.log" \
   && "$BUILD/make-icon" "$BUILD/AppIcon.iconset" >>"$BUILD/icon.log" 2>&1 \
   && iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns" >>"$BUILD/icon.log" 2>&1; then
  ICON_KEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
  echo "-- icon generated"
else
  echo "-- icon step skipped (see build/icon.log)"
fi

# --- bundle metadata ----------------------------------------------------------------------
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$EXE_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
  <key>NSHumanReadableCopyright</key><string>Photo Triage. Works entirely offline.</string>
  $ICON_KEY
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# --- ad-hoc signature (no developer identity needed) ---------------------------------------
if codesign --force --sign - --timestamp=none "$APP" 2>"$BUILD/codesign.log"; then
  codesign --verify --strict "$APP" && echo "-- ad-hoc signed"
else
  echo "!! ad-hoc signing failed (see build/codesign.log); the app is unsigned"
fi

# --- self-test from inside the finished bundle, fixtures in the project's .test-work --------
echo "-- self-test"
mkdir -p "$ROOT/.test-work"
"$APP/Contents/MacOS/$EXE_NAME" --self-test --test-dir "$ROOT/.test-work" | tee "$BUILD/self-test.log" | tail -4
if [ "${#BUILT[@]}" -gt 1 ] && arch -x86_64 /usr/bin/true 2>/dev/null; then
  echo "-- self-test (x86_64 slice under Rosetta)"
  arch -x86_64 "$APP/Contents/MacOS/$EXE_NAME" --self-test --test-dir "$ROOT/.test-work" | tee "$BUILD/self-test-x86_64.log" | tail -1
fi

if [ "$RUN_UI_TEST" = "1" ]; then
  echo "-- scripted UI check (windows will appear briefly)"
  UI_DIR="$ROOT/.test-work/ui"
  rm -rf "$UI_DIR"; mkdir -p "$UI_DIR"
  # Started through LaunchServices, as when double-clicked. The app creates its own
  # run folder inside UI_DIR and writes ui-test.log and screenshots there.
  open -n -W "$APP" --args --ui-test "$UI_DIR" || true
  UI_LOG="$(find "$UI_DIR" -name ui-test.log | head -1)"
  if [ -n "$UI_LOG" ]; then
    cp "$UI_LOG" "$BUILD/ui-test.log"
    rm -rf "$BUILD/ui-screenshots"; cp -R "$(dirname "$UI_LOG")/screenshots" "$BUILD/ui-screenshots"
    grep -E "^  \(" "$BUILD/ui-test.log" || true
    tail -1 "$BUILD/ui-test.log"
    grep -q "UI CHECK PASSED" "$BUILD/ui-test.log" || { echo "!! UI check failed (see build/ui-test.log)"; exit 1; }
  else
    echo "!! UI check produced no log (no window session available?)"; exit 1
  fi
fi

# --- package: app + README only. Settings files are never included. --------------------------
STAGE="$BUILD/stage/$APP_NAME"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP_NAME.app"
cp "$ROOT/README.txt" "$STAGE/README.txt"
if find "$STAGE" "$DIST" -name '*Settings*.json' | grep -q .; then
  echo "!! a settings file was found in the package; refusing to ship it"; exit 1
fi
(cd "$BUILD/stage" && ditto -c -k --sequesterRsrc --keepParent "$APP_NAME" "$DIST/$APP_NAME.zip")

echo
echo "== Result =="
echo "App:           $APP"
echo "ZIP:           $DIST/$APP_NAME.zip ($(du -h "$DIST/$APP_NAME.zip" | cut -f1 | tr -d ' '))"
echo "Architectures: $(lipo -archs "$APP/Contents/MacOS/$EXE_NAME")"
echo "Minimum macOS: $(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")"
echo "Bundle id:     $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
echo "Signature:     $(codesign -dv "$APP" 2>&1 | grep -E '^Signature=' || echo unsigned)"
