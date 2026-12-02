"""Verify supplied QA signing and Firebase config. Never print secret values."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

PACKAGE = "com.navinjournal.navin_journal_consumer"
PROJECT = "navin-journal"
APP_ID = "1:616344293110:android:3d4bb43b56f2640055e6d7"
SHA1 = "5f2f8d5590e229c6ad3b4f4154685beb1431f7e7"
SHA256 = "452ac55d058c2dc1388124103eb511863bffed3947a4e8386b0d0518f02ee79b"

def require(ok):
    if not ok:
        raise ValueError("Identity QA configuration did not match expected project/certificate")

def main():
    os.umask(0o077)
    for name in ("NJ_QA_KEYSTORE_BASE64", "NJ_QA_KEYSTORE_PASSWORD", "NJ_FIREBASE_CONFIG_BASE64"):
        require(bool(os.environ.get(name)))
    raw = base64.b64decode(os.environ["NJ_FIREBASE_CONFIG_BASE64"], validate=True)
    require(len(raw) <= 65536)
    config = json.loads(raw)
    require(config["project_info"]["project_id"] == PROJECT)
    clients = [c for c in config["client"] if c["client_info"]["android_client_info"]["package_name"] == PACKAGE]
    require(len(clients) == 1)
    client = clients[0]
    require(client["client_info"]["mobilesdk_app_id"] == APP_ID)
    android = [c for c in client["oauth_client"] if c["client_type"] == 1 and
               c["android_info"]["package_name"] == PACKAGE and
               c["android_info"]["certificate_hash"].lower() == SHA1]
    web = [c["client_id"] for c in client["oauth_client"] if c["client_type"] == 3]
    require(len(android) >= 1 and len(web) == 1)
    require(bool(re.fullmatch(r"616344293110-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com", web[0])))
    api = client["api_key"]
    require(len(api) == 1 and bool(re.fullmatch(r"AIza[A-Za-z0-9_-]{20,100}", api[0]["current_key"])))
    key = base64.b64decode(os.environ["NJ_QA_KEYSTORE_BASE64"], validate=True)
    require(1 <= len(key) <= 65536)
    password = os.environ["NJ_QA_KEYSTORE_PASSWORD"]
    require(bool(re.fullmatch(r"[a-zA-Z0-9_-]{16,128}", password)))
    # Fixed private path in runner temp; exclusive creation, no repository file.
    path = Path(os.environ["RUNNER_TEMP"]) / "navin-journal-qa-signing.p12"
    with path.open("xb") as handle:
        handle.write(key)
    try:
        listing = subprocess.run(["keytool", "-list", "-v", "-keystore", str(path),
            "-storetype", "PKCS12", "-alias", "navin-journal-qa",
            "-storepass:env", "NJ_QA_KEYSTORE_PASSWORD", "-J-Duser.language=en"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True, text=True).stdout
        require("PrivateKeyEntry" in listing)
        cert = subprocess.run(["keytool", "-exportcert", "-keystore", str(path),
            "-storetype", "PKCS12", "-alias", "navin-journal-qa",
            "-storepass:env", "NJ_QA_KEYSTORE_PASSWORD"], stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, check=True).stdout
        require(hashlib.sha1(cert).hexdigest() == SHA1)
        require(hashlib.sha256(cert).hexdigest() == SHA256)
        # Derived values can otherwise evade GitHub's original secret masking.
        for value in (web[0], api[0]["current_key"], password):
            print("::add-mask::" + value)
        values = {
            "NAVIN_AUTH_QA": "1",
            "NAVIN_GOOGLE_WEB_CLIENT_ID": web[0],
            "NAVIN_FIREBASE_APP_ID": APP_ID,
            "NAVIN_FIREBASE_PROJECT_ID": PROJECT,
            "NAVIN_FIREBASE_API_KEY": api[0]["current_key"],
            "NJ_QA_KEYSTORE_PATH": str(path),
        }
        with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as env:
            for name, value in values.items():
                env.write(name + "=" + value + "\n")
    except BaseException:
        path.unlink(missing_ok=True)
        raise
    print("Firebase project, Android OAuth client and persistent QA certificate verified")

if __name__ == "__main__":
    try:
        main()
    except Exception:
        raise SystemExit("Identity QA preflight failed; check the three repository secrets. No fallback signing.")
