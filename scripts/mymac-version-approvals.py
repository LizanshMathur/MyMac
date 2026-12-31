#!/usr/bin/env python3
"""Offline version approval validation and bundle checks for IT tooling."""

import json
import os
import plistlib
import re
import stat
import subprocess
import sys
import unicodedata
from contextlib import ExitStack
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional
from xml.parsers.expat import ExpatError


SNAPSHOT_LIMIT = 128_000
CATALOG_LIMIT = 65_536
MAPPING_LIMIT = 512_000
PLIST_LIMIT = 256 * 1024
UTC = timezone.utc


class Invalid(ValueError):
    pass


class Unavailable(OSError):
    pass


def unique_object(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise Invalid("Duplicate JSON key")
        obj[key] = value
    return obj


def read_regular(path, limit, *, directory=None):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
        with os.fdopen(fd, "rb") as handle:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode):
                raise Unavailable("Input is not a regular file")
            if not 0 < info.st_size <= limit:
                raise Invalid("Input is empty or exceeds its byte limit")
            data = handle.read(limit + 1)
            if len(data) != info.st_size or len(data) > limit:
                raise Invalid("Input changed while reading or exceeds its byte limit")
            return data
    except OSError:
        raise Unavailable("Input is missing, linked, or unreadable") from None


def document(data):
    def invalid_constant(_):
        raise Invalid("Invalid JSON number")

    try:
        value = json.loads(data.decode("utf-8"), object_pairs_hook=unique_object, parse_constant=invalid_constant)
    except (ValueError, RecursionError):
        raise Invalid("Malformed JSON document") from None
    if not isinstance(value, dict):
        raise Invalid("Expected a JSON object")
    return value


def control(character):
    return unicodedata.category(character) in {"Cc", "Cf", "Cs"}


def text(value, limit):
    return (isinstance(value, str) and 1 <= len(value) <= limit and not value.isspace()
            and not any(map(control, value)))


def population(value):
    return isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,119}", value) is not None


def bundle_id(value):
    return (isinstance(value, str) and len(value) <= 255
            and re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", value) is not None)


def token(value):
    return text(value, 60) and not any(char.isspace() for char in value)


def path_parts(value, *, managed=True):
    prefix = "/Applications/" if managed else "/"
    if not isinstance(value, str) or not value.startswith(prefix) or not value.endswith(".app"):
        return None
    parts = value[len(prefix):].split("/")
    if parts[-1] == ".app" or any(part in {"", ".", ".."} for part in parts) or any(map(control, value)):
        return None
    return parts


def validate_targets(targets, path_key, id_key, *, minimum=1):
    if not isinstance(targets, list) or not minimum <= len(targets) <= 50:
        raise Invalid("Invalid target count")
    paths = set()
    for target in targets:
        if not isinstance(target, dict) or not path_parts(target.get(path_key)) or not bundle_id(target.get(id_key)):
            raise Invalid("Invalid app path or bundle identifier")
        key = unicodedata.normalize("NFC", target[path_key])
        if key in paths:
            raise Invalid("Duplicate app path")
        paths.add(key)


def parse_timestamp(value):
    if not isinstance(value, str) or not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z", value):
        raise Invalid("Expected a UTC whole-second timestamp")
    try:
        return datetime(*(int(part) for part in re.split(r"[-T:]", value[:-1])), tzinfo=UTC)
    except ValueError:
        raise Invalid("Invalid Gregorian timestamp") from None


def timestamp(value):
    return value.isoformat(timespec="seconds").replace("+00:00", "Z")


def valid_policy(policy):
    return (isinstance(policy, dict) and population(policy.get("population"))
            and type(policy.get("maxAgeHours")) is int and 1 <= policy["maxAgeHours"] <= 8_760)


@dataclass
class Snapshot:
    reason: Optional[str]
    generated_at: Optional[datetime] = None
    expires_at: Optional[datetime] = None
    versions: dict = field(default_factory=dict)


def decode_snapshot(data, policy, now):
    if not valid_policy(policy):
        return Snapshot("noPolicy" if policy is None else "invalidPolicy")
    if data is None:
        return Snapshot("unavailable")
    try:
        if len(data) > SNAPSHOT_LIMIT:
            raise Invalid("Snapshot exceeds its byte limit")
        snapshot = document(data)
        if type(snapshot.get("schemaVersion")) is not int or snapshot["schemaVersion"] != 1 or not population(snapshot.get("population")):
            raise Invalid("Invalid snapshot schema or population")
        generated = parse_timestamp(snapshot.get("generatedAt"))
        targets = snapshot.get("targets")
        validate_targets(targets, "path", "bundleId")
        if not all(token(target.get("approvedVersion")) for target in targets):
            raise Invalid("Invalid approved version")
    except Invalid:
        return Snapshot("malformed")
    if snapshot["population"] != policy["population"]:
        return Snapshot("wrongPopulation")
    if generated > now:
        return Snapshot("future", generated)
    age = timedelta(hours=policy["maxAgeHours"])
    if now - generated > age:
        return Snapshot("stale", generated)
    # The expiry can exceed datetime's maximum only with a clock in year 9999 near its end.
    expires = generated + min(age, datetime.max.replace(tzinfo=UTC) - generated)
    return Snapshot(None, generated, expires,
                    {(entry["path"], entry["bundleId"]): entry["approvedVersion"] for entry in targets})


def read_snapshot(path, policy, now):
    if not valid_policy(policy):
        return decode_snapshot(None, policy, now)
    try:
        return decode_snapshot(read_regular(path, SNAPSHOT_LIMIT), policy, now)
    except Invalid:
        return Snapshot("malformed")
    except Unavailable:
        return Snapshot("unavailable")


def load_catalog(path):
    catalog = document(read_regular(path, CATALOG_LIMIT))
    if type(catalog.get("schema")) is not int or catalog["schema"] != 1:
        raise Invalid("Invalid catalog schema")
    targets = catalog.get("targets")
    validate_targets(targets, "expectedPath", "bundleID", minimum=0)
    for target in targets:
        if not text(target.get("appName"), 120) or (target.get("approvedVersion") is not None
                                                   and not text(target["approvedVersion"], 60)):
            raise Invalid("Invalid catalog app name or explicit approval")
        aliases = target.get("aliases", [])
        if not isinstance(aliases, list) or len(aliases) > 20 or not all(text(alias, 120) for alias in aliases):
            raise Invalid("Invalid catalog aliases")
    return catalog


def load_mapping(path):
    mapping = document(read_regular(path, MAPPING_LIMIT))
    if not population(mapping.get("population")):
        raise Invalid("Invalid mapping population")
    targets = mapping.get("targets")
    validate_targets(targets, "path", "bundleId")
    for target in targets:
        package_id = target.get("jamfPackageId")
        if not text(target.get("name"), 120) or not isinstance(package_id, str) or not re.fullmatch(r"[1-9][0-9]*", package_id):
            raise Invalid("Invalid mapping app name or Jamf package identifier")
        if "approvedVersion" in target:
            valid = (token(target["approvedVersion"]) and text(target.get("expectedPackageFileName"), MAPPING_LIMIT)
                     and "versionPattern" not in target and "versionField" not in target)
        else:
            valid = (target.get("versionField") in ("fileName", "packageName", "notes")
                     and text(target.get("versionPattern"), 256) and "expectedPackageFileName" not in target)
        if not valid:
            raise Invalid("Invalid or ambiguous Jamf mapping rule")
    return mapping


def check_output(path):
    try:
        mode = path.lstat().st_mode
    except FileNotFoundError:
        return
    if not stat.S_ISREG(mode):
        raise Invalid("Snapshot output must be absent or a regular file")


def publish(candidate, output, expected_population):
    data = read_regular(candidate, SNAPSHOT_LIMIT)
    policy = {"population": expected_population, "maxAgeHours": 1}
    if decode_snapshot(data, policy, datetime.now(UTC)).reason is not None:
        raise Invalid("Candidate snapshot failed approval validation")
    check_output(output)
    os.replace(candidate, output)


def read_bundle(root, parts):
    directory_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    try:
        with ExitStack() as stack:
            directory = os.open(root, directory_flags)
            stack.callback(os.close, directory)
            for index, part in enumerate([*parts, "Contents"]):
                try:
                    directory = os.open(part, directory_flags, dir_fd=directory)
                except FileNotFoundError:
                    if index < len(parts):
                        return "missingAtConfiguredPath", {}
                    raise
                stack.callback(os.close, directory)
            payload = plistlib.loads(read_regular("Info.plist", PLIST_LIMIT, directory=directory))
        if isinstance(payload, dict) and text(payload.get("CFBundleIdentifier"), 255):
            return None, payload
    except (OSError, ValueError, OverflowError, TypeError, ExpatError, plistlib.InvalidFileException, RecursionError):
        pass
    return "unreadableBundleMetadata", {}


def observe(path, name, configured_id, *, root, parts, now, approved=None, snapshot=None):
    status, metadata = read_bundle(root, parts)
    identity = metadata.get("CFBundleIdentifier")
    version = metadata.get("CFBundleShortVersionString")
    build = metadata.get("CFBundleVersion")
    version = version if text(version, 60) else None
    build = build if text(build, 60) else None
    source, reason = "none", "unconfiguredTarget"
    generated, expires = None, None
    if status is None:
        if configured_id is not None and identity != configured_id:
            status = "bundleIdentifierMismatch"
        elif version is None:
            status = "unreadableBundleMetadata"
    if status is not None:
        approved, reason = None, "bundleUnverified"
    else:
        if approved is not None:
            source, reason = "explicit", None
        elif snapshot is not None:
            approved = snapshot.versions.get((path, configured_id))
            if approved is None:
                reason = snapshot.reason or "missingTarget"
            else:
                source, reason = "snapshot", None
                generated, expires = timestamp(snapshot.generated_at), timestamp(snapshot.expires_at)
        if approved is None:
            status = "installedWithoutApprovedVersion"
        else:
            status = "approvedVersionMatch" if version == approved else "approvedVersionMismatch"
    return {"name": name, "path": path, "configuredBundleId": configured_id, "installedBundleId": identity,
            "approvedVersion": approved, "installedVersion": version, "installedBuild": build, "status": status,
            "approvalSource": source, "approvalReason": reason, "approvalGeneratedAt": generated,
            "approvalExpiresAt": expires, "observedAt": timestamp(now)}


def check(snapshot_path, catalog_path, *, root=Path("/Applications"), now):
    catalog = load_catalog(catalog_path)
    snapshot = read_snapshot(snapshot_path, catalog.get("approvalSnapshot"), now)
    results = [observe(target["expectedPath"], target["appName"], target["bundleID"], root=root,
                       parts=path_parts(target["expectedPath"]), now=now,
                       approved=target.get("approvedVersion"), snapshot=snapshot)
               for target in catalog["targets"]]
    return {"catalogGeneratedAt": timestamp(snapshot.generated_at) if snapshot.generated_at else None,
            "checkedAt": timestamp(now), "snapshotStatus": snapshot.reason or "valid", "results": results}


def inspect(path, *, now):
    parts = path_parts(path, managed=False)
    if parts is None:
        raise Invalid("inspect requires an absolute .app path without linked or relative components")
    return observe(path, parts[-1], None, root=Path("/"), parts=parts, now=now)


def main(args):
    try:
        if args[0] == "limit-response":
            limit = int(args[1])
            data = sys.stdin.buffer.read(limit + 1)
            if len(data) > limit:
                raise Invalid("Jamf response exceeds its byte limit")
            sys.stdout.buffer.write(data)
        elif args[0] == "bounded-jq":
            return subprocess.run(["jq", *args[1:]], timeout=2).returncode
        elif args[0] == "prepare-sync":
            check_output(Path(args[2]))
            print(json.dumps(load_mapping(args[1])))
        elif args[0] == "publish":
            publish(Path(args[1]), Path(args[2]), args[3])
        elif args[0] == "check":
            print(json.dumps(check(args[1], args[2], now=datetime.now(UTC))))
        elif args[0] == "inspect":
            print(json.dumps(inspect(args[1], now=datetime.now(UTC))))
        else:
            raise Invalid("Unknown admin operation")
    except (Invalid, Unavailable) as error:
        print(error, file=sys.stderr)
        return 1
    except (OSError, ValueError, IndexError, subprocess.TimeoutExpired):
        print("Could not complete the approval operation", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
