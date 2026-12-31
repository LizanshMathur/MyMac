#!/usr/bin/env python3
"""Cross-language snapshot cases and offline CLI checks on temporary bundles."""

import json
import os
import plistlib
import runpy
import subprocess
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
ADMIN = runpy.run_path(str(ROOT / "scripts/mymac-version-approvals.py"))


def parity():
    table = json.loads((ROOT / "Tests/ApprovalCases.json").read_bytes())
    assert ADMIN["parse_timestamp"]("0001-01-01T00:00:00Z").timestamp() == -62_135_596_800
    for row in table["cases"]:
        raw = row["snapshot"]
        raw = None if raw is None else raw.encode("utf-8")
        if "padTo" in row:
            raw = raw.ljust(row["padTo"], b" ")
        result = ADMIN["decode_snapshot"](raw, json.loads(row.get("policy", table["policy"])),
                                          ADMIN["parse_timestamp"](row.get("now", table["now"])))
        key = (row.get("lookupPath", "/Applications/Example Browser.app"), row.get("lookupBundle", "org.example.browser"))
        version = result.versions.get(key)
        actual = result.reason or ("valid" if version else "missingTarget")
        assert actual == row["expected"], (row["name"], actual)
        if actual == "valid":
            assert version == row.get("version", "10.2"), row["name"]
    print(f"PASS: {len(table['cases'])} shared Python approval contract cases.")


def offline(work):
    now = ADMIN["parse_timestamp"]("2026-12-28T10:00:00Z")
    apps = work / "apps"
    catalog = work / "catalog.json"
    snapshot = work / "snapshot.json"
    path = "/Applications/Publisher/Example Browser.app"
    bundle = "org.example.browser"
    other_path = "/Applications/Second Copy.app"
    extra_path = "/Applications/Unconfigured Copy.app"
    policy = {"population": "example-lab", "maxAgeHours": 24}
    targets = [{"expectedPath": path, "bundleID": bundle, "appName": "Example Browser"},
               {"expectedPath": other_path, "bundleID": bundle, "appName": "Second Copy"}]
    approved = [{"path": path, "bundleId": bundle, "approvedVersion": "10.2"},
                {"path": extra_path, "bundleId": bundle, "approvedVersion": "10.2"}]

    def install(app_path, identity=bundle, version="10.2"):
        plist = apps.joinpath(*ADMIN["path_parts"](app_path), "Contents", "Info.plist")
        plist.parent.mkdir(parents=True, exist_ok=True)
        plist.write_bytes(plistlib.dumps({"CFBundleIdentifier": identity, "CFBundleShortVersionString": version,
                                         "CFBundleVersion": "17"}))
        return plist

    def write_catalog(policy_value=policy, entries=targets):
        catalog.write_text(json.dumps({"schema": 1, "targets": entries, "approvalSnapshot": policy_value}), encoding="utf-8")

    def write_snapshot(generated_at=now, group=policy["population"]):
        snapshot.write_text(json.dumps({"schemaVersion": 1, "population": group, "generatedAt": ADMIN["timestamp"](generated_at),
                                        "targets": approved}), encoding="utf-8")

    def check():
        return ADMIN["check"](snapshot, catalog, root=apps, now=now)

    def first():
        return check()["results"][0]

    plist = install(path, version="10.2.0")
    install(other_path)
    install(extra_path)
    write_catalog(entries=[dict(targets[0], aliases=["Atelier Écriture", "Writing Desk"])])
    assert ADMIN["load_catalog"](catalog)["targets"][0]["aliases"] == ["Atelier Écriture", "Writing Desk"]
    for bad_aliases in [None, "Writing Desk", [" "], ["A\u200fB"], ["é" * 121], ["Alias"] * 21]:
        write_catalog(entries=[dict(targets[0], aliases=bad_aliases)])
        try:
            ADMIN["load_catalog"](catalog)
        except ADMIN["Invalid"]:
            pass
        else:
            raise AssertionError("Invalid catalog aliases accepted")
    write_catalog()
    write_snapshot(now - timedelta(hours=24))
    rows = check()["results"]
    assert [row["path"] for row in rows] == [path, other_path]
    assert rows[0]["status"] == "approvedVersionMismatch" and rows[0]["approvalSource"] == "snapshot"
    assert rows[0]["approvalExpiresAt"] == rows[0]["observedAt"] == ADMIN["timestamp"](now)
    assert rows[1]["status"] == "installedWithoutApprovedVersion" and rows[1]["approvalReason"] == "missingTarget"
    install(path)
    assert first()["status"] == "approvedVersionMatch"
    for stamp, group, reason in [(now - timedelta(hours=24, seconds=1), "example-lab", "stale"),
                                 (now + timedelta(seconds=1), "example-lab", "future"),
                                 (now, "other-lab", "wrongPopulation")]:
        write_snapshot(stamp, group)
        assert check()["snapshotStatus"] == reason and first()["approvalReason"] == reason
        assert first()["status"] == "installedWithoutApprovedVersion" and first()["installedBuild"] == "17"
    write_catalog({"population": "example-lab", "maxAgeHours": True}, [dict(targets[0], approvedVersion="10.2.0")])
    assert check()["snapshotStatus"] == "invalidPolicy" and first()["approvalSource"] == "explicit"
    assert first()["status"] == "approvedVersionMismatch" and first()["approvalExpiresAt"] is None
    write_snapshot()
    write_catalog(policy, [dict(targets[0], approvedVersion="10.2.0")])
    assert first()["approvalSource"] == "explicit" and first()["status"] == "approvedVersionMismatch"
    snapshot.unlink()
    assert check()["snapshotStatus"] == "unavailable" and first()["status"] == "approvedVersionMismatch"
    write_catalog()
    assert first()["status"] == "installedWithoutApprovedVersion"
    snapshot.symlink_to(plist)
    assert check()["snapshotStatus"] == "unavailable" and first()["installedVersion"] == "10.2"
    snapshot.unlink()
    snapshot.write_text("{", encoding="utf-8")
    assert check()["snapshotStatus"] == "malformed"
    write_snapshot()
    install(path, identity="org.example.other")
    assert first()["status"] == "bundleIdentifierMismatch" and first()["approvedVersion"] is None
    install(path, version=17)
    assert first()["status"] == "unreadableBundleMetadata" and first()["approvedVersion"] is None
    plist.unlink()
    plist.symlink_to(install(other_path))
    assert first()["status"] == "unreadableBundleMetadata"
    plist.unlink()
    os.mkfifo(plist)
    assert first()["status"] == "unreadableBundleMetadata"
    plist.unlink()
    plist.write_bytes(b" " * (ADMIN["PLIST_LIMIT"] + 1))
    assert first()["status"] == "unreadableBundleMetadata"
    contents = plist.parent
    contents.rename(work / "Contents")
    contents.symlink_to(work / "Contents", target_is_directory=True)
    assert first()["status"] == "unreadableBundleMetadata"
    contents.unlink()
    contents.parent.rmdir()
    assert first()["status"] == "missingAtConfiguredPath"
    contents.parent.symlink_to(apps / "Second Copy.app", target_is_directory=True)
    assert first()["status"] == "unreadableBundleMetadata"

    cli = ["bash", str(ROOT / "scripts/mymac-app-versions.sh")]
    missing = subprocess.run([*cli, "check", str(snapshot)], text=True, capture_output=True)
    assert missing.returncode != 0 and not missing.stdout and "separately approved" in missing.stderr
    write_catalog(policy, [])
    write_snapshot(datetime.now(timezone.utc))
    result = subprocess.check_output([*cli, "check", str(snapshot), str(catalog)], text=True)
    assert json.loads(result)["snapshotStatus"] == "valid" and json.loads(result)["results"] == []
    result = subprocess.check_output([*cli, "inspect", str(apps / "Second Copy.app")], text=True)
    advisory = json.loads(result)
    assert advisory["installedVersion"] == "10.2" and advisory["approvalSource"] == "none"
    catalog.write_text("{", encoding="utf-8")
    invalid = subprocess.run([*cli, "check", str(snapshot), str(catalog)], text=True, capture_output=True)
    assert invalid.returncode != 0 and not invalid.stdout and str(catalog) not in invalid.stderr
    print("PASS: offline catalog scope, exact comparison, precedence, freshness, safe bundle reads, and CLI usage.")


if __name__ == "__main__":
    parity()
    with tempfile.TemporaryDirectory() as directory:
        offline(Path(directory).resolve())
