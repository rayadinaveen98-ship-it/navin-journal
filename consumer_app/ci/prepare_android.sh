#!/usr/bin/env bash
# Generate an isolated, disposable QA shell. Never edit the diagnostic app.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TARGET="$ROOT/_apk03_consumer"
if [[ -e "$TARGET" || -L "$TARGET" ]]; then
  echo "Refusing to overwrite an existing QA shell: $TARGET" >&2
  exit 1
fi
flutter create --no-pub --org com.navinjournal \
  --project-name navin_journal_consumer --platforms=android "$TARGET"
cp -R "$ROOT/consumer_app/lib/." "$TARGET/lib/"
rm -f "$TARGET/test/widget_test.dart"
cp -R "$ROOT/consumer_app/test/." "$TARGET/test/"
cp "$ROOT/consumer_app/pubspec.yaml" "$TARGET/pubspec.yaml"
# Replace the generated lint include (its package is not in consumer pubspec).
cp "$ROOT/consumer_app/analysis_options.yaml" "$TARGET/analysis_options.yaml"
# Relative path dependencies remain valid because TARGET is a sibling.
NATIVE="$TARGET/android/app/src/main/kotlin"
mkdir -p "$NATIVE/com/navinjournal/navin_journal_consumer" "$NATIVE/com/navinjournal/security/spike"
cp "$ROOT/consumer_app/native/MainActivity.kt" "$NATIVE/com/navinjournal/navin_journal_consumer/"
if [[ "${NAVIN_AUTH_QA:-0}" == "1" ]]; then
  cp "$ROOT/consumer_app/native/auth/GoogleAccountBridge.kt" "$NATIVE/com/navinjournal/navin_journal_consumer/"
  cp "$ROOT/consumer_app/native/auth/CloudHttpsBridge.kt" "$NATIVE/com/navinjournal/navin_journal_consumer/"
else
  cp "$ROOT/consumer_app/native/auth/GoogleAccountBridgeDisabled.kt" "$NATIVE/com/navinjournal/navin_journal_consumer/GoogleAccountBridge.kt"
fi
cp "$ROOT/spikes/key_lifecycle/android/src/main/kotlin/com/navinjournal/security/spike/AndroidKeystoreKeyProtector.kt" \
  "$NATIVE/com/navinjournal/security/spike/"
RES="$TARGET/android/app/src/main/res"
mkdir -p "$RES/drawable" "$RES/mipmap-anydpi-v26"
cp "$ROOT/prototype/brand/android/drawable/"*.xml "$RES/drawable/"
cp "$ROOT/prototype/brand/android/mipmap-anydpi-v26/navin_journal_ic_launcher.xml" \
  "$RES/mipmap-anydpi-v26/ic_launcher.xml"
# API 23–25 fallback vector uses the approved foreground paths and sage tile.
python3 "$ROOT/consumer_app/ci/configure_android.py" "$TARGET"
cd "$TARGET"
flutter pub get
