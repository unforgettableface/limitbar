#!/usr/bin/env python3
"""Compare signed Roomies artifacts without launching apps or contacting CloudKit."""

import argparse
import json
import plistlib
import subprocess
from pathlib import Path

ENV = "com.apple.developer.icloud-container-environment"
CONTAINERS = "com.apple.developer.icloud-container-identifiers"
SERVICES = "com.apple.developer.icloud-services"


def checks(info, rights, expected_id, expected_container, expected_build=None):
    config = {
        "bundle": info.get("CFBundleIdentifier"),
        "build": info.get("CFBundleVersion"),
        "runtime_environment": info.get("LBCloudEnvironment"),
        "runtime_container": info.get("LBCloudContainer"),
        "signed_environment": rights.get(ENV),
        "signed_containers": rights.get(CONTAINERS),
    }
    expected = {
        "bundle": expected_id,
        "runtime_environment": "Production",
        "runtime_container": expected_container,
        "signed_environment": "Production",
    }
    if expected_build is not None:
        expected["build"] = expected_build
    errors = [f"{key}: expected {want!r}, got {config[key]!r}"
              for key, want in expected.items() if config[key] != want]
    containers = rights.get(CONTAINERS)
    if not isinstance(containers, list) or expected_container not in containers:
        errors.append(f"required container absent from signed entitlement: {expected_container}")
    services = rights.get(SERVICES)
    if not isinstance(services, list) or "CloudKit" not in services:
        errors.append("CloudKit missing from signed entitlements")
    return config, errors


def inspect(app):
    candidates = (app / "Contents" / "Info.plist", app / "Info.plist")
    plist = next((item for item in candidates if item.is_file()), None)
    if plist is None:
        raise ValueError("app bundle Info.plist missing")
    subprocess.run(["codesign", "--verify", "--strict", str(app)],
                   check=True, capture_output=True)
    entitlements = subprocess.run(
        ["codesign", "-d", "--entitlements", ":-", str(app)],
        check=True, capture_output=True,
    ).stdout
    with plist.open("rb") as stream:
        return plistlib.load(stream), plistlib.loads(entitlements)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mac-app", type=Path, required=True)
    parser.add_argument("--ios-app", type=Path, required=True)
    parser.add_argument("--mac-bundle", required=True)
    parser.add_argument("--ios-bundle", required=True)
    parser.add_argument("--container", required=True)
    parser.add_argument("--ios-build", required=True)
    args = parser.parse_args()
    results = {}
    for name, app, bundle, build in (
        ("mac", args.mac_app, args.mac_bundle, None),
        ("ios", args.ios_app, args.ios_bundle, args.ios_build),
    ):
        try:
            info, rights = inspect(app)
            config, errors = checks(info, rights, bundle, args.container, build)
        except (OSError, ValueError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
            config, errors = {}, [f"cannot verify app bundle ({type(error).__name__})"]
        results[name] = {"configuration": config, "failures": errors}
    ready = not any(value["failures"] for value in results.values())
    print(json.dumps({"artifact_preflight_pass": ready, **results}, indent=2))
    return 0 if ready else 1


if __name__ == "__main__":
    raise SystemExit(main())
