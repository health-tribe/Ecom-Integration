#!/usr/bin/env bash
# Reproducible Android APK, iOS Pods & thinned IPA size measurement script
# for Health Tribe Care Intelligence & Host Integration.
#
# Usage (from healthtribe_care_intelligence/ or any directory):
#   ./tools/measure_native_sizes.sh [path_to_flutter_app_dir]
#   (from example/: ../tools/measure_native_sizes.sh .)
#
# Never modifies repository files or fabricates measurements. Explicitly
# marks Android APK / iOS IPA builds as PENDING when SDKs/signing are absent.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKG_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
RAW_TARGET="${1:-$PKG_ROOT/example}"

if [ ! -d "$RAW_TARGET" ]; then
  echo "ERROR: Target directory does not exist: $RAW_TARGET" >&2
  exit 1
fi
TARGET_DIR="$(cd "$RAW_TARGET" && pwd)"

echo "=== Health Tribe Native Size Measurement ==="
echo "Target app directory: $TARGET_DIR"

echo ""
echo "--- 1. iOS Pods Footprint (GoogleMLKit & Transitive Frameworks) ---"
if [ -d "$TARGET_DIR/ios/Pods" ]; then
  du -sh "$TARGET_DIR/ios/Pods/GoogleMLKit"* "$TARGET_DIR/ios/Pods/MLKit"* 2>/dev/null || echo "No GoogleMLKit pods found under $TARGET_DIR/ios/Pods"
  echo "Podfile.lock MLKit versions:"
  grep -E "GoogleMLKit|MLKit" "$TARGET_DIR/ios/Podfile.lock" 2>/dev/null || true
else
  echo "PENDING_POD_INSTALL: $TARGET_DIR/ios/Pods not present. Run 'flutter pub get && (cd ios && pod install)'."
fi

echo ""
echo "--- 2. Android Release Split-ABI APK Measurement ---"
if [ -f "$TARGET_DIR/android/gradlew" ]; then
  if command -v flutter >/dev/null 2>&1 && flutter build apk --help >/dev/null 2>&1; then
    if (cd "$TARGET_DIR" && flutter build apk --release --split-per-abi --analyze-size); then
      ls -lh "$TARGET_DIR/build/app/outputs/flutter-apk/"*.apk 2>/dev/null || true
    else
      echo "PENDING_ANDROID_DEVICE_BUILD: Android SDK build failed or offline dependencies unavailable."
    fi
  else
    echo "PENDING_ANDROID_DEVICE_BUILD: Flutter Android toolchain unavailable."
  fi
else
  echo "Skipped: No android/gradlew under $TARGET_DIR"
fi

echo ""
echo "--- 3. iOS Archive / Thinned IPA Measurement ---"
if command -v xcodebuild >/dev/null 2>&1 && [ -d "$TARGET_DIR/ios/Runner.xcworkspace" ]; then
  echo "Run inside $TARGET_DIR with signing profile:"
  echo "  flutter build ipa --release --analyze-size --export-options-plist=ExportOptions.plist"
  echo "Status: PENDING_XCODE_ARCHIVE (requires Apple Distribution / Development signing identity)"
else
  echo "Status: PENDING_XCODE_ARCHIVE (xcodebuild or Runner.xcworkspace unavailable)"
fi
