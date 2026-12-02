"""Configure only the newly generated consumer QA Android project."""
from pathlib import Path
import re
import os
import sys
import xml.etree.ElementTree as ET

target = Path(sys.argv[1]).resolve()
if target.name != "_apk03_consumer":
    raise SystemExit("Unexpected generated directory")
app = target / "android/app"
gradle = app / "build.gradle.kts"
if not gradle.is_file():
    raise SystemExit("Expected Flutter Kotlin Gradle template")
s = gradle.read_text()
app_id = "com.navinjournal.navin_journal_consumer"
if not re.search(r'applicationId\s*=\s*"' + re.escape(app_id) + '"', s):
    raise SystemExit("Unexpected consumer application ID")
s, n = re.subn(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = maxOf(23, flutter.minSdkVersion)", s)
if n != 1:
    raise SystemExit("Unexpected minSdk template; review required")
# Deliberately prevent Android release tasks from compiling a candidate.
s += """
// QA source only. Do not allow release packaging.
tasks.configureEach {
    if (name.contains("Release", ignoreCase = true)) {
        doFirst { throw GradleException("Navin Journal consumer release is not approved") }
    }
}
"""
auth_qa = os.environ.get("NAVIN_AUTH_QA", "0") == "1"
if auth_qa:
    fields = {
        "nj_google_web_client": os.environ.get("NAVIN_GOOGLE_WEB_CLIENT_ID", ""),
        "nj_firebase_app_id": os.environ.get("NAVIN_FIREBASE_APP_ID", ""),
        "nj_firebase_project": os.environ.get("NAVIN_FIREBASE_PROJECT_ID", ""),
        "nj_firebase_api_key": os.environ.get("NAVIN_FIREBASE_API_KEY", ""),
    }
    if (not re.fullmatch(r"[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com", fields["nj_google_web_client"])
        or not re.fullmatch(r"1:[0-9]+:android:[a-fA-F0-9]+", fields["nj_firebase_app_id"])
        or not re.fullmatch(r"[a-z][a-z0-9-]{4,29}", fields["nj_firebase_project"])
        or not re.fullmatch(r"AIza[A-Za-z0-9_-]{20,100}", fields["nj_firebase_api_key"])):
        raise SystemExit("Explicit Navin Journal identity QA configuration required")
    values = app / "src/main/res/values"
    values.mkdir(parents=True, exist_ok=True)
    resources = ET.Element("resources")
    for name, value in fields.items():
        ET.SubElement(resources, "string", {"name": name, "translatable": "false"}).text = value
    ET.ElementTree(resources).write(values / "navin_identity_qa.xml", encoding="utf-8", xml_declaration=True)
    if not os.environ.get("NJ_QA_KEYSTORE_PATH") or not os.environ.get("NJ_QA_KEYSTORE_PASSWORD"):
        raise SystemExit("Persistent QA signing configuration required")
    s += """
android {
    signingConfigs {
        getByName("debug") {
            storeFile = file(System.getenv("NJ_QA_KEYSTORE_PATH"))
            storeType = "PKCS12"
            storePassword = System.getenv("NJ_QA_KEYSTORE_PASSWORD")
            keyAlias = "navin-journal-qa"
            keyPassword = System.getenv("NJ_QA_KEYSTORE_PASSWORD")
        }
    }
    buildTypes.getByName("debug") {
        signingConfig = signingConfigs.getByName("debug")
    }
}
dependencies {
    implementation("androidx.credentials:credentials:1.5.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.5.0")
    implementation("com.google.android.libraries.identity.googleid:googleid:1.1.1")
    implementation(platform("com.google.firebase:firebase-bom:35.2.0"))
    implementation("com.google.firebase:firebase-auth")
}
"""
gradle.write_text(s)
manifest = app / "src/main/AndroidManifest.xml"
ns = "http://schemas.android.com/apk/res/android"
a = "{" + ns + "}"
ET.register_namespace("android", ns)
doc = ET.parse(manifest)
root = doc.getroot()
application = root.find("application")
if application is None:
    raise SystemExit("Missing Android application")
application.set(a + "label", "Navin Journal QA")
application.set(a + "allowBackup", "false")
application.set(a + "fullBackupContent", "false")
application.set(a + "dataExtractionRules", "@xml/no_consumer_backup")
application.set(a + "usesCleartextTraffic", "false")
application.set(a + "icon", "@mipmap/ic_launcher")
activity = application.find("activity")
if activity is None:
    raise SystemExit("Missing main activity")
activity.set(a + "launchMode", "singleTask")
# Preserve Flutter template lifecycle config; do not lock orientation.
doc.write(manifest, encoding="utf-8", xml_declaration=True)
res = app / "src/main/res"
(res / "xml").mkdir(exist_ok=True)
(res / "xml/no_consumer_backup.xml").write_text("""<?xml version="1.0" encoding="utf-8"?>
<data-extraction-rules>
  <cloud-backup><exclude domain="root" path="."/><exclude domain="file" path="."/><exclude domain="database" path="."/><exclude domain="sharedpref" path="."/><exclude domain="external" path="."/><exclude domain="device_root" path="."/><exclude domain="device_file" path="."/><exclude domain="device_database" path="."/><exclude domain="device_sharedpref" path="."/></cloud-backup>
  <device-transfer><exclude domain="root" path="."/><exclude domain="file" path="."/><exclude domain="database" path="."/><exclude domain="sharedpref" path="."/><exclude domain="external" path="."/><exclude domain="device_root" path="."/><exclude domain="device_file" path="."/><exclude domain="device_database" path="."/><exclude domain="device_sharedpref" path="."/></device-transfer>
</data-extraction-rules>
""")
# Remove generated Flutter launcher bitmaps; replace with approved vector
# geometry. Adaptive icon already copied for API26+.
for image in res.glob("mipmap-*/ic_launcher.png"):
    image.unlink()
fallback = res / "mipmap-anydpi"
fallback.mkdir(exist_ok=True)
foreground = ET.parse(res / "drawable/navin_journal_launcher_foreground.xml")
vector = foreground.getroot()
tile = ET.Element("path", {a+"fillColor": "#475A43",
    a+"pathData": "M22,0 H86 Q108,0 108,22 V86 Q108,108 86,108 H22 Q0,108 0,86 V22 Q0,0 22,0 Z"})
vector.insert(0, tile)
foreground.write(fallback / "ic_launcher.xml", encoding="utf-8", xml_declaration=True)
# Android's debug/profile templates may include INTERNET for Flutter tooling.
# No network permission is added to the main manifest; no release is built.
if auth_qa:
    ET.SubElement(root, "uses-permission", {a + "name": "android.permission.INTERNET"})
    doc.write(manifest, encoding="utf-8", xml_declaration=True)
if not auth_qa and root.findall("uses-permission"):
    permissions = {e.get(a+"name") for e in root.findall("uses-permission")}
    if "android.permission.INTERNET" in permissions:
        raise SystemExit("Unexpected main-manifest network permission")
print("Consumer QA manifest, app ID, minSdk and launcher resources configured")
