"""Verify KB admin checks and redacted diagnostics with fictional content."""

import json
import subprocess
import sys
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
BASE = ROOT / "Resources/knowledge-base.json"
EXAMPLE = ROOT / "Resources/knowledge-base.import.example.json"
PRIVATE_MARKER = "Fictional private article text."


def main():
    with tempfile.TemporaryDirectory() as directory:
        fixture = Path(directory) / "fixture.json"
        index = Path(directory) / "index.txt"
        command = [sys.executable, str(ROOT / "scripts/check-kb.py")]

        def run(source, expected):
            result = subprocess.run([*command, str(source), str(index), "--base", str(BASE)],
                                    text=True, capture_output=True)
            assert result.returncode == expected, result.stderr
            assert PRIVATE_MARKER not in result.stdout + result.stderr
            return result

        index.write_text("example 1001\nEXAMPLE-1002\nexample-writer-install\n", encoding="utf-8")
        assert run(EXAMPLE, 0).stdout.strip() == "Covered 3 of 3 indexed references"
        index.write_text("fictional-unlisted\n", encoding="utf-8")
        assert run(EXAMPLE, 1).stdout.strip() == "Covered 0 of 1 indexed references"
        article = {"id": "fictional-one", "question": "Fictional question", "answer": PRIVATE_MARKER}
        for action in ["installChrome", "checkPhotoshop", "chooseApp", "none", {"type": "chooseApp"},
                       {"type": "none"}, {"type": "checkApp", "bundleID": "org.example.writer"}]:
            fixture.write_text(json.dumps({"schema": 1, "articles": [dict(article, action=action)]}), encoding="utf-8")
            run(fixture, 1)
        for schema, articles in [
            (True, [article]), (1.0, [article]), (1, []),
            (1, [article, dict(article, id="Fictional.One")]), (1, [dict(article, id="kb.mac 001")]),
            (1, [dict(article, id="---")]), (1, [dict(article, title=" ")]),
            (1, [dict(article, steps=["x" * 1001])]), (1, [dict(article, aliases=["A"] * 31)]),
            (1, [dict(article, action=None)]), (1, [dict(article, action={"type": "installApp"})]),
            (1, [dict(article, action={"type": "checkApp", "bundleID": "org..writer"})]),
            (1, [dict(article, action={"type": "chooseApp", "recipient": PRIVATE_MARKER})]),
            (1, [dict(article, action={"type": "checkApp", "bundleID": "org.example.writer", "path": "/tmp/fixture"})]),
        ]:
            fixture.write_text(json.dumps({"schema": schema, "articles": articles}), encoding="utf-8")
            run(fixture, 2)
        fixture.write_text('{"schema":1,"schema":1,"articles":[]}', encoding="utf-8")
        run(fixture, 2)
        index.write_text("~/private!", encoding="utf-8")
        assert "~/private!" not in run(EXAMPLE, 2).stderr
    print("PASS: KB schema, action shapes, normalized references, size limits, index coverage and redacted errors.")


if __name__ == "__main__":
    main()
