#!/usr/bin/env bash
# Reproducible APK & iOS Pod / IPA size delta measurement script for Health Tribe Care Intelligence.
# Usage:
#   ./tools/measure_native_sizes.sh [path_to_host_copy_or_example]
#
# Does NOT modify any repository files; inspects CocoaPods & Gradle outputs or builds
# release artifacts when Android SDK / Xcode signing identities are available.

set -euo pipefail

TARGET_DIR="${1:-$(cd "$(dirname "$0")/.." && pwd)/example}"
echo "=== Health Tribe Native Size Measurement ==="
echo "Target directory: $TARGET_DIR"

if [ ! -d "$TARGET_DIR" ]; then
  echo "ERROR: Target directory does not exist: $TARGET_DIR" >&2
  exit 1
fi

echo ""
echo "--- 1. iOS Pods Footprint (GoogleMLKit & Transitive Frameworks) ---"
if [ -d "$TARGET_DIR/ios/Pods" ]; then
  du -sh "$TARGET_DIR/ios/Pods/GoogleMLKit"* "$TARGET_DIR/ios/Pods/MLKit"* 2>/dev/null || echo "No GoogleMLKit pods materialized under $TARGET_DIR/ios/Pods"
  echo "Podfile.lock MLKit versions:"
  grep -E "GoogleMLKit|MLKit" "$TARGET_DIR/ios/Podfile.lock" 2>/dev/null || true
else
  echo "PENDING_POD_INSTALL: $TARGET_DIR/ios/Pods not present. Run 'flutter pub get && (cd ios && pod install)' first."
fi

echo ""
echo "--- 2. Android APK Release Measurement ---"
if [ -f "$TARGET_DIR/android/gradlew" ]; then
  echo "Running flutter build apk --release --analyze-size (requires Android SDK/NDK)..."
  if (cd "$TARGET_DIR" && flutter build apk --release --split-per-abi --analyze-size); then
    ls -lh "$TARGET_DIR/build/app/outputs/flutter-apk/"*.apk 2>/dev/null || true
  else
    echo "PENDING_ANDROID_DEVICE_BUILD: Android SDK build failed or offline dependencies unavailable."
  fi
else
  echo "Skipped: No android/gradlew under $TARGET_DIR"
fi

echo ""
echo "--- 3. iOS Archive / Thinned IPA Measurement ---"
if command -v xcodebuild >/dev/null 2>&1 && [ -d "$TARGET_DIR/ios/Runner.xcworkspace" ]; then
  echo "To measure thinned App Store / Ad-Hoc IPA delta with ExportOptions.plist:"
  echo "  flutter build ipa --release --analyze-size --export-options-plist=ExportOptions.plist"
  echo "Status: PENDING_XCODE_ARCHIVE (requires Apple Distribution / Development signing profile)"
else
  echo "Status: PENDING_XCODE_ENV (xcodebuild or Runner.xcworkspace unavailable)"
fi
