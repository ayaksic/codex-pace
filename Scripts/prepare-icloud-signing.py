#!/usr/bin/env python3
"""Select a local macOS profile for Pace and emit only its required entitlements."""
import datetime
import fnmatch
import hashlib
import json
import pathlib
import plistlib
import shutil
import subprocess
import sys

BUNDLE_ID = "com.andrew.codex-pace"
KVS = "com.apple.developer.ubiquity-kvstore-identifier"


def authorized_entitlements(profile, identity, now, device_ids=()):
    ent = profile.get("Entitlements", {})
    teams = profile.get("TeamIdentifier", [])
    prefixes = profile.get("ApplicationIdentifierPrefix", [])
    if (not teams or not prefixes or "OSX" not in profile.get("Platform", [])
            or profile["ExpirationDate"] <= now or not identity
            or ("ProvisionedDevices" in profile and not
                set(device_ids).intersection(d.upper() for d in profile["ProvisionedDevices"]))
            or not any(hashlib.sha1(cert).hexdigest().lower() == identity.lower()
                       for cert in profile.get("DeveloperCertificates", []))):
        return None
    team, prefix = teams[0], prefixes[0]
    app_id = f"{prefix}.{BUNDLE_ID}"
    store_id = f"{team}.{BUNDLE_ID}"
    if (not fnmatch.fnmatchcase(app_id, ent.get("com.apple.application-identifier", ""))
            or not fnmatch.fnmatchcase(store_id, ent.get(KVS, ""))
            or ent.get("com.apple.developer.team-identifier") != team):
        return None
    return {"com.apple.application-identifier": app_id,
            "com.apple.developer.team-identifier": team, KVS: store_id}


def prepare(contents, entitlements_path, identity, supplied):
    if supplied:
        paths = [pathlib.Path(supplied).expanduser()]
    else:
        library = pathlib.Path.home() / "Library"
        directories = [library / "Developer/Xcode/UserData/Provisioning Profiles",
                       library / "MobileDevice/Provisioning Profiles"]
        paths = [p for d in directories for p in d.glob("*.provisionprofile")]
    candidates = []
    device_ids = None
    for path in paths:
        result = subprocess.run(["/usr/bin/security", "cms", "-D", "-i", str(path)], capture_output=True)
        if result.returncode:
            continue
        profile = plistlib.loads(result.stdout)
        if "ProvisionedDevices" in profile and device_ids is None:
            # Apple silicon development profiles use the provisioning UDID.
            # Hardware identifiers are compared locally and never logged.
            hardware = subprocess.check_output(["/usr/sbin/system_profiler", "SPHardwareDataType", "-json"])
            mac = json.loads(hardware)["SPHardwareDataType"][0]
            device_ids = {str(value).upper() for key, value in mac.items()
                          if key.lower() in ("provisioning_udid", "platform_uuid")}
        entitlements = authorized_entitlements(profile, identity, datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None), device_ids or ())
        if entitlements:
            candidates.append((profile["ExpirationDate"], path, entitlements))
    if not candidates:
        if supplied:
            sys.exit("The configured iCloud profile must authorize Codex Pace, its signing certificate, and key-value storage.")
        print("Building with local settings only (no matching iCloud profile).")
        return
    _, path, entitlements = max(candidates, key=lambda item: item[0])
    shutil.copyfile(path, contents / "embedded.provisionprofile")
    entitlements_path.write_bytes(plistlib.dumps(entitlements))
    print("Signing with iCloud key-value storage.")


if __name__ == "__main__":
    prepare(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3], sys.argv[4])
