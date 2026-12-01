# Navin Journal consumer source — APK 03

Separate consumer QA package on the approved milestone branch. Existing APK 01/02 diagnostic paths are untouched. Consumer welcome/setup, encrypted vault, writer, library, discovery, preferences, archive and conflict paths are staged. No private-data clearance or release.

Android generation recipe: `bash consumer_app/ci/prepare_android.sh` from repository checkout; requires Flutter stable with Dart >=3.10 and Java 17. It refuses an existing generated shell. Run analysis/test from _apk03_consumer. The dedicated QA workflow is staged, but no request file has been committed and no checks/build executed. See docs/APK03_ANDROID_QA_INFRASTRUCTURE.md for deliberate CI trigger and checks-only mode. Final fonts, approved feature gaps, native emulator/hardware QA and security review remain open.
