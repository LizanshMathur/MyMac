#!/usr/bin/env python3
"""Exercise public-source preflight with isolated, fictional inputs."""

import shutil
import stat
import subprocess
import sys
import tempfile
import uuid
import warnings
import zipfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MANIFEST = "release/public-files.txt"
ZIP_NAME = "My Mac-source.zip"
CHECK = (sys.executable, "scripts/check-public-source.py")


def main():
    with tempfile.TemporaryDirectory() as directory:
        fixture = Path(directory)
        work = fixture / "workspace"
        names = (ROOT / MANIFEST).read_text(encoding="utf-8").splitlines()
        for name in names:
            target = work / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / name, target)

        def run(*command, error=None, hidden=None):
            result = subprocess.run(command, cwd=work, capture_output=True, text=True)
            if error:
                assert result.returncode == 1 and error in result.stderr, (error, result.returncode, result.stderr)
            else:
                assert result.returncode == 0, result.stderr
            if hidden:
                assert hidden not in result.stdout + result.stderr, "preflight disclosed a fixture value"
            return result.stdout

        run(*CHECK)
        run("zsh", "scripts/package-source.zsh")
        run(*CHECK, ZIP_NAME)
        good_zip = (work / ZIP_NAME).read_bytes()
        run("zsh", "scripts/package-source.zsh")
        assert (work / ZIP_NAME).read_bytes() == good_zip
        candidate = fixture / "candidate.zip"

        def write_member(archive, name, data, mode=stat.S_IFREG | 0o644):
            member = zipfile.ZipInfo(name)
            member.create_system = 3
            member.external_attr = mode << 16
            archive.writestr(member, data)

        def zip_fixture(*, extra=None, changed=None, missing=None):
            with zipfile.ZipFile(work / ZIP_NAME) as approved, zipfile.ZipFile(candidate, "w") as bad:
                for name in names:
                    if name == missing:
                        continue
                    if changed and changed[0] == name:
                        write_member(bad, *changed)
                    else:
                        write_member(bad, name, approved.read(name))
                if extra:
                    with warnings.catch_warnings():
                        warnings.simplefilter("ignore", UserWarning)
                        write_member(bad, extra, b"Fictional fixture")

        for name in ("Private/config.txt", "docs/nested.zip", "fixture.pkg", "graphify-out/graph.json",
                     "managed-targets.json", "organization-logo.png", "admin/custom.xlsx", "Resources/Organization-Logo.PNG", ".env", "sample.pem", ".github/fixture", "../fixture.txt",
                     "/fixture.txt", "C:/fixture.txt", "README.md"):
            zip_fixture(extra=name)
            run(*CHECK, candidate, error="ZIP contains duplicate, forbidden, or unsafe paths", hidden=name)
        zip_fixture(extra="docs/unreviewed.md")
        run(*CHECK, candidate, error="ZIP membership differs")
        for name in ("README.md", "LICENSE"):
            zip_fixture(missing=name)
            run(*CHECK, candidate, error="ZIP membership differs")
        with zipfile.ZipFile(work / ZIP_NAME) as archive:
            license_bytes = archive.read("LICENSE")
            assert license_bytes == (ROOT / "LICENSE").read_bytes()
            assert license_bytes.startswith(b"MIT License\n\nCopyright (c) 2026 Lizansh Mathur\n")
        workbook_name = "admin/MyMac-KB-Template.xlsx"
        workbook = work / workbook_name
        approved_workbook = workbook.read_bytes()
        template_sources = ("admin/MyMac-KB-Template.xlsx", "admin/MyMac-KB-Template.csv", "admin/built-in-ids.js")
        approved_template = {name: (work / name).read_bytes() for name in template_sources}
        run(sys.executable, "scripts/build-kb-template.py")
        assert approved_template == {name: (work / name).read_bytes() for name in template_sources}
        workbook.write_bytes(approved_workbook + b"modified")
        run(*CHECK, error="reviewed workbook bytes changed")
        run("zsh", "scripts/package-source.zsh", error="reviewed workbook bytes changed")
        assert (work / ZIP_NAME).read_bytes() == good_zip
        workbook.write_bytes(approved_workbook)
        zip_fixture(changed=(workbook_name, approved_workbook + b"modified"))
        run(*CHECK, candidate, error="differs from the reviewed source bytes")
        readme = work / "README.md"
        original = readme.read_bytes()
        zip_fixture(changed=("README.md", b"!" + original[1:]))
        run(*CHECK, candidate, error="differs from the reviewed source bytes")
        for mode in (stat.S_IFLNK | 0o777, stat.S_IFIFO | 0o644):
            zip_fixture(changed=("README.md", b"fictional-target", mode))
            run(*CHECK, candidate, error="is nonregular")
        candidate.write_bytes(good_zip + b"trailing data")
        run(*CHECK, candidate, error="unexpected leading, trailing, or directory data")

        for indicator, error in (
            ("-----BEGIN " + "PRIVATE KEY-----", "private key marker"),
            ("test-review@" + "candidate" + ".com", "unapproved mailbox"),
            ("https:" + "//candidate" + ".com/review", "unapproved URL"),
            ("host" + "name = candidate" + ".com", "unapproved host assignment"),
            ("tenant.candidate" + ".com", "unapproved bare host"),
            ("/" + "Users/fictional-person", "developer home path"),
            ("api_" + "key = sample-marker-743781", "literal credential assignment"),
            ("client_" + "secret: sample-marker-492414", "literal credential assignment"),
        ):
            readme.write_bytes(original + b"\n" + indicator.encode())
            run(*CHECK, error=error, hidden=indicator)
            run("zsh", "scripts/package-source.zsh", error=error, hidden=indicator.rsplit(" ", 1)[-1])
            assert (work / ZIP_NAME).read_bytes() == good_zip
        readme.write_bytes(original)
        denylist = fixture / "indicators.txt"
        marker = "Fictional marker " + uuid.uuid4().hex
        denylist.write_text(marker.lower() + "\n", encoding="utf-8")
        run(*CHECK, "--denylist", denylist)
        private_dir = work / "Private"
        private_dir.mkdir()
        private_denylist = private_dir / denylist.name
        shutil.copy2(denylist, private_denylist)
        readme.write_bytes(original + b"\n" + marker.encode())
        run(*CHECK, "--denylist", private_denylist, error="owner-defined indicator", hidden=marker)
        readme.write_bytes(original)

        manifest = work / MANIFEST
        original_manifest = manifest.read_text(encoding="utf-8")
        for entry in ("README.md", "../README.md", "/README.md", "docs/", "docs/*.md", ".env"):
            manifest.write_text(original_manifest + entry + "\n", encoding="utf-8")
            run(*CHECK, error="manifest contains duplicate, forbidden, or unsafe paths")
        manifest.write_text(original_manifest.replace("README.md\n", ""), encoding="utf-8")
        run(*CHECK, error="unlisted public file")
        manifest.write_text(original_manifest, encoding="utf-8")
        readme.unlink()
        run(*CHECK, error="is unreadable")
        outside = fixture / "README.md"
        outside.write_bytes(original)
        readme.symlink_to(outside)
        run(*CHECK, error="link or nonregular file")
        readme.unlink()
        readme.write_bytes(original)
        source_dir = work / "Sources"
        moved_sources = fixture / "Sources"
        source_dir.rename(moved_sources)
        source_dir.symlink_to(moved_sources, target_is_directory=True)
        run(*CHECK, error="is unreadable")
        source_dir.unlink()
        moved_sources.rename(source_dir)

        print("PASS: deterministic ZIP, archive and workspace failures, private indicators, and last good ZIP retention.")

        if shutil.which("git"):
            run("git", "init", "--quiet", "--template=")
            ignored = ["Private/file", "dist/file", "graphify-out/graph.json", "examples/archive.zip", "__MACOSX/file",
                       ".DS_Store", ".env.lab", "credentials.json", ".source.fixture/file", "Resources/managed-targets.json",
                       "organization-logo.png", "Resources/Organization-Logo.PNG"]
            for name in ignored:
                run("git", "check-ignore", "--no-index", "--quiet", "--", name)
            for name in (MANIFEST, "docs/RELEASE_CHECKLIST.md", "Resources/managed-targets.example.json",
                         "Resources/managed-targets.schema.json"):
                result = subprocess.run(["git", "check-ignore", "--no-index", "--quiet", "--", name], cwd=work)
                assert result.returncode == 1
            run(*CHECK, "--index", error="index is missing")
            run("git", "-c", "core.autocrlf=false", "add", "--", *names)
            run(*CHECK, "--index")
            readme.write_bytes(original + b"\nFictional draft edit.")
            run(*CHECK, "--index", error="differs from the reviewed source")
            print("PASS: ignore rules and read-only index preflight in a temporary Git fixture.")


if __name__ == "__main__":
    main()
