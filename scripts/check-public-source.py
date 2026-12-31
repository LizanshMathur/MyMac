#!/usr/bin/env python3
"""Validate and package My Mac's public source allowlist."""

import argparse
import hashlib
import io
import os
import re
import stat
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from contextlib import ExitStack
from pathlib import Path
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[1]
MANIFEST = "release/public-files.txt"
OUTPUT = "My Mac-source.zip"
FILE_LIMIT = 2_000_000
LOCAL_NAMES = set("""
    .git .github .gitlab .circleci private dist graphify-out __macosx .ds_store .build __pycache__
    .aws .ssh .netrc .npmrc .pypirc .env .venv venv .git-credentials id_rsa id_ed25519 credentials.json secrets.json
    agents.md context.md tasks my_mac_sop.md pilot_checklist.md release_report.md
    review.md release_roadmap.md publication_draft.md devicemac.png
    managed-targets.json managed-knowledge-base.json app-version-snapshot.json organization-logo.png
""".split())
LOCAL_EXTENSIONS = set("""
    app zip tar tgz gz bz2 xz 7z rar pkg dmg log pyc pem key p12 pfx mobileprovision xlsx xls xlsm
""".split())
WORKBOOK = "admin/MyMac-KB-Template.xlsx"
WORKBOOK_SHA256 = "6b3fe36841d208706af2ad51d4fd872679038b8d4f6962b44edc7806c11eb258"
WORKBOOK_PARTS = {
    "[Content_Types].xml", "_rels/.rels", "xl/_rels/workbook.xml.rels", "xl/styles.xml",
    "xl/workbook.xml", "xl/worksheets/sheet1.xml", "xl/worksheets/sheet2.xml",
}
OFFICIAL_URLS = {
    "http://schemas.openxmlformats.org/drawingml/2006/main",
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument",
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet",
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles",
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme",
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings",
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships",
    "http://schemas.openxmlformats.org/package/2006/content-types",
    "http://schemas.openxmlformats.org/package/2006/relationships",
    "http://schemas.openxmlformats.org/spreadsheetml/2006/main",
    "https://developer.apple.com/documentation/security/secstaticcodecheckvalidity%28_%3A_%3A_%3A%29",
    "https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/",
    "https://developer.apple.com/documentation/security/resolving-common-notarization-issues",
    "https://learn.jamf.com/r/en-US/jamf-pro-documentation-current/Package_Deployment",
    "https://learn.microsoft.com/en-us/intune/app-management/deployment/add-unmanaged-pkg-macos",
    "https://learn.microsoft.com/en-gb/defender-endpoint/mac-support-sys-ext",
    "https://support.apple.com/guide/deployment/distribute-packages-dep873c25ac4/web",
    "http://www.apple.com/DTDs/PropertyList-1.0.dtd",
    "https://developer.jamf.com/jamf-pro/reference/get_v1-packages-id",
}
EMAIL = re.compile(r"[a-z0-9_.+%'-]+@([a-z0-9-]+(?:\.[a-z0-9-]+)+)", re.I)
URL = re.compile(r"\b(?:https?|s?ftp|ssh)://(?:[a-z0-9]|\[[a-f0-9:]+\])[a-z0-9.:/%@?&=~_+#\[\]-]*", re.I)
PRIVATE_HOST = re.compile(
    r"\b[a-z0-9-]+\.(?:internal|corp|local|lan)(?![a-z0-9_.-])|\b(?:\d{1,3}\.){3}\d{1,3}\b", re.I,
)
BARE_HOST = re.compile(r"(?<![\w.-])(?:[a-z0-9-]+\.)+(?:com|org|net|edu|gov|io|co|cloud|dev|ai)(?![\w.-])", re.I)
HOST_ASSIGNMENT = re.compile(
    r"\b(?:host(?:name)?|domain|server|(?:[a-z0-9_]*_)?(?:base_url|endpoint|jamf_pro_url))"
    r"[\"']?\s*[:=]\s*[\"']?([a-z0-9-]+(?:\.[a-z0-9-]+)+)", re.I,
)
LITERAL = r"[a-z0-9][a-z0-9._~+/=@%-]*"
CREDENTIAL_NAME = (
    r"(?:[a-z0-9_]*[_-])?(?:client[_-]?secret|(?:access|refresh|auth)[_-]?token|token|"
    r"api[_-]?key|password|secret|private[_-]?key)"
)
CREDENTIAL = re.compile(
    rf"\b{CREDENTIAL_NAME}[\"']?[^\S\n]*(?:[:=][^\S\n]*[\"']|=[^\S\n]*)({LITERAL})"
    rf"|^[^\S\n]*{CREDENTIAL_NAME}:[^\S\n]*({LITERAL})", re.I | re.M,
)
KEY_BLOCK = re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----")
TOKEN_PREFIX = re.compile(r"\b(?:gh[pousr]_|github_pat_|xox[baprs]-|AKIA|ASIA)[A-Za-z0-9_-]{16,}\b")
HOME_PATH = re.compile(r"/(?:Users|home)/[A-Za-z0-9._-]+|[A-Za-z]:[\\/]Users[\\/][A-Za-z0-9._-]+", re.I)


class PreflightError(Exception):
    pass


def local_path(name):
    if name == WORKBOOK:
        return False
    return any(
        part in LOCAL_NAMES or part.startswith((".env.", ".build.", ".source."))
        or part.rpartition(".")[2] in LOCAL_EXTENSIONS
        for part in name.lower().split("/")
    )


def safe_path(name):
    return (re.fullmatch(r"[A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*", name)
            and not any(part in {".", ".."} for part in name.split("/"))
            and not local_path(name))


def read_source(name):
    *parents, leaf = name.split("/")
    directory_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    with ExitStack() as stack:
        directory = os.open(ROOT, directory_flags)
        stack.callback(os.close, directory)
        for parent in parents:
            directory = os.open(parent, directory_flags, dir_fd=directory)
            stack.callback(os.close, directory)
        if not stat.S_ISREG(os.stat(leaf, dir_fd=directory, follow_symlinks=False).st_mode):
            raise PreflightError("manifest input is a link or nonregular file")
        fd = os.open(leaf, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
        with os.fdopen(fd, "rb") as source:
            mode = os.fstat(fd).st_mode
            if not stat.S_ISREG(mode):
                raise PreflightError("manifest input is a nonregular file")
            data = source.read(FILE_LIMIT + 1)
            if len(data) > FILE_LIMIT:
                raise PreflightError("manifest input exceeds the size limit")
    return data, 0o100755 if mode & stat.S_IXUSR else 0o100644


def check_contents(data, name, denylist):
    if name == WORKBOOK:
        if hashlib.sha256(data).hexdigest() != WORKBOOK_SHA256:
            raise PreflightError("reviewed workbook bytes changed")
        with zipfile.ZipFile(io.BytesIO(data)) as workbook:
            if len(workbook.namelist()) != len(WORKBOOK_PARTS) or set(workbook.namelist()) != WORKBOOK_PARTS:
                raise PreflightError("reviewed workbook contains unexpected parts")
            for part in workbook.namelist():
                check_contents(workbook.read(part), part, denylist)
        return
    contents = data.decode("utf-8")
    if any(ord(char) < 32 and char not in "\n\r\t" for char in contents):
        raise PreflightError("unexpected control character in public source")
    for rule, pattern in (("private key marker", KEY_BLOCK), ("credential token", TOKEN_PREFIX),
                          ("developer home path", HOME_PATH)):
        if pattern.search(contents):
            raise PreflightError(f"{rule} in public source")
    host_scan = contents
    if name == "scripts/pkg-common.zsh":
        # Apple's Developer ID certificate OIDs are not IPv4 address literals.
        host_scan = re.sub(r"certificate (?:1\[field\.1\.2\.840\.113635\.100\.6\.2\.6"
                           r"|leaf\[field\.1\.2\.840\.113635\.100\.6\.1\.13)\] exists", "", contents)
    if PRIVATE_HOST.search(host_scan):
        raise PreflightError("host indicator in public source")
    if any(not host.lower().endswith(".invalid") for host in EMAIL.findall(contents)):
        raise PreflightError("unapproved mailbox in public source")
    if any(not host.lower().endswith(".invalid") for host in HOST_ASSIGNMENT.findall(contents)):
        raise PreflightError("unapproved host assignment in public source")
    for address in URL.findall(contents):
        parts = urlsplit(address)
        if address not in OFFICIAL_URLS and not (
            (parts.hostname or "").endswith(".invalid") and parts.username is None and parts.password is None
        ):
            raise PreflightError("unapproved URL in public source")
    if BARE_HOST.search(URL.sub(" ", contents)):
        raise PreflightError("unapproved bare host in public source")
    for literal, yaml in CREDENTIAL.findall(contents):
        if name != "Tests/JamfSync.zsh" or (literal or yaml) not in {"fixture", "mock-token"}:
            raise PreflightError("literal credential assignment in public source")
    if any(indicator in contents.casefold() for indicator in denylist):
        raise PreflightError("owner-defined indicator in public source")


def collect_sources(denylist):
    entries = read_source(MANIFEST)[0].decode("utf-8").splitlines()
    if not 1 <= len(entries) <= 256 or MANIFEST not in entries:
        raise PreflightError("manifest must list itself and contain at most 256 files")
    if len({name.casefold() for name in entries}) != len(entries) or not all(map(safe_path, entries)):
        raise PreflightError("manifest contains duplicate, forbidden, or unsafe paths")
    sources = {}
    total = 0
    for index, name in enumerate(entries, 1):
        try:
            data, mode = read_source(name)
            check_contents(data, name, denylist)
        except PreflightError as error:
            raise PreflightError(f"manifest entry {index}: {error}") from None
        except (OSError, ValueError):
            raise PreflightError(f"manifest entry {index} is unreadable, linked, or invalid") from None
        total += len(data)
        if total > 16_000_000:
            raise PreflightError("public source exceeds the total size limit")
        sources[name] = data, mode
    check_workspace(set(sources))
    return sources


def check_workspace(expected):
    directories = {parent.as_posix() for name in expected for parent in Path(name).parents}

    def walk_error(_):
        raise PreflightError("cannot inspect public workspace paths")

    for parent, subdirectories, files in os.walk(ROOT, onerror=walk_error):
        for folder in subdirectories[:]:
            name = (Path(parent) / folder).relative_to(ROOT).as_posix()
            if local_path(name):
                subdirectories.remove(folder)
            elif name not in directories or (Path(parent) / folder).is_symlink():
                raise PreflightError("workspace has an unlisted public directory or link")
        for file in files:
            name = (Path(parent) / file).relative_to(ROOT).as_posix()
            if name not in expected and not local_path(name):
                raise PreflightError("workspace has an unlisted public file")


def check_archive(path, sources):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as payload:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise PreflightError("ZIP input is a nonregular file")
        raw = payload.read(18_000_001)
    if not 22 <= len(raw) <= 18_000_000:
        raise PreflightError("ZIP is truncated or above the size limit")
    signature, disk, start_disk, disk_count, entry_count, size, offset, comment = struct.unpack_from(
        "<4s4H2LH", raw, len(raw) - 22
    )
    if (signature != b"PK\x05\x06" or disk or start_disk or comment or disk_count != entry_count
            or offset + size != len(raw) - 22):
        raise PreflightError("ZIP has unexpected leading, trailing, or directory data")
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        members = archive.infolist()
        names = [member.orig_filename for member in members]
        if len({name.casefold() for name in names}) != len(names) or not all(map(safe_path, names)):
            raise PreflightError("ZIP contains duplicate, forbidden, or unsafe paths")
        if set(names) != sources.keys():
            raise PreflightError("ZIP membership differs from the public manifest")
        if len(members) != entry_count:
            raise PreflightError("ZIP contains unexpected archive metadata")
        next_header = 0
        for index, member in enumerate(sorted(members, key=lambda item: item.header_offset), 1):
            expected, _ = sources[member.orig_filename]
            if (member.create_system != 3 or not stat.S_ISREG(member.external_attr >> 16)
                    or member.comment or member.extra or member.flag_bits
                    or member.compress_type not in {zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED}):
                raise PreflightError(f"ZIP member {index} is nonregular or has unexpected metadata")
            if member.header_offset != next_header:
                raise PreflightError(f"ZIP member {index} does not follow the preceding data")
            name_size, extra_size = struct.unpack_from("<HH", raw, next_header + 26)
            if name_size != len(member.orig_filename) or extra_size:
                raise PreflightError(f"ZIP member {index} has unexpected local metadata")
            next_header += 30 + name_size + member.compress_size
            if member.file_size != len(expected) or archive.read(member) != expected:
                raise PreflightError(f"ZIP member {index} differs from the reviewed source bytes")
        if next_header != offset:
            raise PreflightError("ZIP has unexpected data before its directory")
    return hashlib.sha256(raw).hexdigest()


def package(sources):
    output = ROOT / OUTPUT
    if (output.exists() or output.is_symlink()) and not stat.S_ISREG(output.lstat().st_mode):
        raise PreflightError("existing output is a link or nonregular file")
    with tempfile.TemporaryDirectory(dir=ROOT, prefix=".source.") as stage:
        candidate = Path(stage) / "source.zip"
        with zipfile.ZipFile(candidate, "x") as archive:
            for name, (data, mode) in sources.items():
                member = zipfile.ZipInfo(name)
                member.create_system = 3
                member.external_attr = mode << 16
                archive.writestr(member, data, compress_type=zipfile.ZIP_DEFLATED)
        digest = check_archive(candidate, sources)
        if collect_sources(()) != sources:
            raise PreflightError("public sources changed while packaging")
        os.replace(candidate, output)
    return digest


def check_index(sources):
    def git(*args):
        return subprocess.run(["git", "--no-optional-locks", "-C", str(ROOT), *args],
                              env={**os.environ, "GIT_NO_LAZY_FETCH": "1"}, check=True,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout

    try:
        if Path(os.fsdecode(git("rev-parse", "--show-toplevel").rstrip(b"\n"))) != ROOT:
            raise PreflightError("Git index unavailable for this workspace")
    except (OSError, subprocess.CalledProcessError):
        raise PreflightError("Git index unavailable for this workspace") from None
    staged = {}
    for entry in git("ls-files", "--stage", "-z").split(b"\0")[:-1]:
        metadata, name = entry.split(b"\t", 1)
        mode, blob, stage = metadata.split()
        name = os.fsdecode(name)
        if stage != b"0" or name in staged or name not in sources:
            raise PreflightError("Git index contains unapproved, duplicate, or conflicted paths")
        data, expected_mode = sources[name]
        if mode != f"{expected_mode:o}".encode() or git("cat-file", "blob", blob.decode()) != data:
            raise PreflightError("Git index entry differs from the reviewed source type or bytes")
        staged[name] = blob
    if staged.keys() != sources.keys():
        raise PreflightError("Git index is missing public manifest entries")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--package", action="store_true", help="verify and replace the source ZIP")
    mode.add_argument("--index", action="store_true", help="verify a staged publication candidate read-only")
    parser.add_argument("--denylist", type=Path, help="file in Private or outside the checkout, one literal per line")
    parser.add_argument("archive", nargs="?", type=Path, help="verify an existing public ZIP")
    args = parser.parse_args()
    if args.archive and (args.package or args.index):
        parser.error("use the archive path without --package or --index")
    try:
        denylist = []
        if args.denylist:
            denylist_path = args.denylist.resolve(strict=True)
            public_location = ROOT in denylist_path.parents and ROOT / "Private" not in denylist_path.parents
            if public_location or not denylist_path.is_file() or denylist_path.stat().st_size > FILE_LIMIT:
                raise PreflightError("denylist must be a small regular file in Private or outside the checkout")
            denylist = [line.strip().casefold() for line in denylist_path.read_text(encoding="utf-8").splitlines() if line.strip()]
            if not denylist:
                raise PreflightError("denylist must contain at least one nonempty indicator")
        sources = collect_sources(denylist)
        if args.package or args.archive:
            digest = package(sources) if args.package else check_archive(args.archive, sources)
            print(f"PASS: {len(sources)} public ZIP members match the manifest and source bytes. SHA-256 {digest}")
        elif args.index:
            check_index(sources)
            print(f"PASS: Git index matches all {len(sources)} reviewed public files.")
        else:
            print(f"PASS: {len(sources)} public files match the manifest and content checks.")
    except PreflightError as error:
        print(f"Public source preflight failed: {error}.", file=sys.stderr)
        return 1
    except (OSError, ValueError, EOFError, RuntimeError, struct.error,
            subprocess.CalledProcessError, zipfile.BadZipFile, zlib.error):
        print("Public source preflight failed: unreadable or malformed input.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
