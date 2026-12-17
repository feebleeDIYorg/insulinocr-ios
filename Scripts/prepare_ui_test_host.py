#!/usr/bin/env python3
"""Build/install the synthetic share host on a selected iOS Simulator.

No photos, patient fixtures, Apple credentials or physical devices are used.
The host is outside the shipping app's dependency graph.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import uuid

ROOT = Path(__file__).resolve().parents[1]


def select_device(devices, name, version=None, identifier=None):
    candidates = []
    prefix = "com.apple.CoreSimulator.SimRuntime.iOS-"
    for runtime, entries in devices.items():
        if not runtime.startswith(prefix):
            continue
        # Device-specific runtimes append hardware IDs (for example iPhone19-4).
        # Their digits are not part of the OS version.
        version_parts = []
        for part in runtime[len(prefix):].split("-"):
            if not part.isdecimal():
                break
            version_parts.append(int(part))
        if not version_parts:
            continue
        runtime_version = tuple(version_parts)
        for device in entries:
            if not device.get("isAvailable", True):
                continue
            if identifier:
                if device["udid"].lower() != identifier.lower():
                    continue
            elif device["name"] != name or (version and runtime_version != version):
                continue
            candidates.append((runtime_version, device))
    if not candidates:
        raise RuntimeError("Requested iOS Simulator is not available")
    if not identifier and not version:
        booted = [row for row in candidates if row[1]["state"] == "Booted"]
        if booted:
            candidates = booted
        else:
            newest = max(row[0] for row in candidates)
            candidates = [row for row in candidates if row[0] == newest]
    if len(candidates) != 1:
        raise RuntimeError("Ambiguous iOS Simulator selection; set SIMULATOR_UDID")
    return candidates[0][1]


def select_runtime(runtimes, version):
    """The generic iOS runtime of exactly `version`, never a device-specific one.

    Runner images can ship a runtime twice, once per hardware model
    (iOS-27-2-iPhone19-4). Such a runtime only accepts that model.
    """
    expected = "com.apple.CoreSimulator.SimRuntime.iOS-" + "-".join(str(part) for part in version)
    matches = [runtime for runtime in runtimes
               if runtime.get("identifier") == expected and runtime.get("isAvailable", True)]
    if len(matches) != 1:
        raise RuntimeError("iOS " + ".".join(map(str, version)) + " Simulator runtime is not installed")
    return matches[0]["identifier"]


def select_device_type(device_types, name):
    matches = [entry for entry in device_types if entry.get("name") == name]
    if len(matches) != 1:
        raise RuntimeError("Simulator device type " + repr(name) + " is not available")
    return matches[0]["identifier"]


def create_device(name, version):
    """A fresh simulator owned by this run, independent of the image's preinstalled ones."""
    listing = json.loads(subprocess.check_output(
        ["xcrun", "simctl", "list", "runtimes", "devicetypes", "--json"], text=True))
    runtime = select_runtime(listing["runtimes"], version)
    device_type = select_device_type(listing["devicetypes"], name)
    identifier = subprocess.check_output(
        ["xcrun", "simctl", "create", "InsulinOCR QA " + name, device_type, runtime], text=True).strip()
    uuid.UUID(identifier)
    return {"udid": identifier, "name": name, "state": "Shutdown"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", default="iPhone 17 Pro")
    parser.add_argument("--os")
    parser.add_argument("--udid")
    parser.add_argument("--derived-data", default="build/DerivedData")
    parser.add_argument("--create", action="store_true",
                        help="create a fresh simulator for --device on exactly --os (CI)")
    args = parser.parse_args()
    if args.udid:
        uuid.UUID(args.udid)
    version = tuple(int(part) for part in args.os.split(".")) if args.os else None
    if args.create:
        if not version or args.udid:
            parser.error("--create needs --os and excludes --udid")
        device = create_device(args.device, version)
    else:
        manifest = json.loads(subprocess.check_output(
            ["xcrun", "simctl", "list", "devices", "available", "--json"], text=True))
        device = select_device(manifest["devices"], args.device, version, args.udid)
    identifier = device["udid"]
    if device["state"] == "Shutdown":
        subprocess.run(["xcrun", "simctl", "boot", identifier], check=True)
    subprocess.run(["xcrun", "simctl", "bootstatus", identifier, "-b"], check=True)
    derived = (ROOT / args.derived_data).resolve()
    log = ROOT / "build/share-host-preparation.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    command = ["xcodebuild", "-project", str(ROOT / "InsulinOCR.xcodeproj"),
               "-scheme", "InsulinOCRShareTestHost", "-configuration", "Debug",
               "-destination", "platform=iOS Simulator,id=" + identifier,
               "-derivedDataPath", str(derived), "CODE_SIGNING_ALLOWED=NO", "build"]
    print("Preparing synthetic share host on " + device["name"], flush=True)
    with log.open("w") as output:
        result = subprocess.run(command, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT)
    if result.returncode:
        print("\n".join(log.read_text(errors="replace").splitlines()[-25:]), file=sys.stderr)
        raise RuntimeError("Synthetic share host build failed")
    app = derived / "Build/Products/Debug-iphonesimulator/InsulinOCRShareTestHost.app"
    if not app.is_dir():
        raise RuntimeError("Synthetic share host product is missing")
    fixture = ROOT / "InsulinOCRUITests/Fixtures/SyntheticTherapy12Hours.png"
    if (app / "Fixtures" / fixture.name).read_bytes() != fixture.read_bytes():
        raise RuntimeError("Xcode changed the synthetic fixture; copy Fixtures as a folder reference")
    subprocess.run(["xcrun", "simctl", "install", identifier, str(app)], check=True)
    if os.environ.get("GITHUB_ENV"):
        with open(os.environ["GITHUB_ENV"], "a") as output:
            output.write("SIMULATOR_UDID=" + identifier + "\n")
    print("SIMULATOR_UDID=" + identifier, flush=True)


if __name__ == "__main__":
    main()
