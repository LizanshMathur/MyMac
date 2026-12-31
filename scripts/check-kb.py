"""Validate a MyMac schema 1 knowledge base and check its index coverage."""

import argparse
import re
import runpy
from pathlib import Path

approval_tools = runpy.run_path(str(Path(__file__).with_name("mymac-version-approvals.py")))
document = approval_tools["document"]
read_regular = approval_tools["read_regular"]
bundle_id = approval_tools["bundle_id"]
control = approval_tools["control"]

KB_LIMIT = 2_000_000


def key(reference):
    return "".join(char for char in reference if char.isascii() and char.isalnum()).upper()


def reference(value):
    return (isinstance(value, str) and re.fullmatch(r"[a-zA-Z0-9_. -]{1,80}", value)
            and bool(key(value)))


def text(value, limit, multiline=False):
    return (isinstance(value, str) and 1 <= len(value) <= limit and not value.isspace()
            and not any(control(char) and not (multiline and char in "\r\n\t") for char in value))


def valid_action(action):
    if isinstance(action, str):
        return action in {"installChrome", "checkPhotoshop", "chooseApp", "none"}
    if not isinstance(action, dict) or not isinstance(action.get("type"), str):
        return False
    if action["type"] in {"checkApp", "checkCopies"}:
        return action.keys() == {"type", "bundleID"} and bundle_id(action["bundleID"])
    return action.keys() == {"type"} and action["type"] in {"chooseApp", "none"}


def entries(article, field, count, size, multiline=False):
    values = article.get(field)
    return values is None or (isinstance(values, list) and len(values) <= count
                              and all(text(value, size, multiline) for value in values))


def read_kb(path):
    data = document(read_regular(path, KB_LIMIT))
    articles = data.get("articles")
    if type(data.get("schema")) is not int or data["schema"] != 1:
        raise ValueError("Expected KB schema 1.")
    if not isinstance(articles, list) or not 1 <= len(articles) <= 1000:
        raise ValueError("Expected 1–1,000 articles.")
    ids, references = set(), set()
    for number, article in enumerate(articles, start=1):
        if not isinstance(article, dict):
            raise ValueError(f"Article {number} must be an object.")
        article_id, kb_number = article.get("id"), article.get("kbNumber")
        if not reference(article_id) or (kb_number is not None and not reference(kb_number)):
            raise ValueError(f"Article {number} has an invalid reference.")
        normalized = key(article_id)
        if normalized in ids:
            raise ValueError(f"Article {number} repeats a normalized article ID.")
        ids.add(normalized)
        references.add(normalized)
        if kb_number:
            references.add(key(kb_number))
        question = article.get("question")
        title = article.get("title")
        if not (text(question, 500) and text(question if title is None else title, 200)
                and text(article.get("answer"), 4000, True) and entries(article, "steps", 12, 1000, True)
                and entries(article, "aliases", 30, 500) and entries(article, "installAliases", 20, 120)):
            raise ValueError(f"Article {number} has invalid text, steps or aliases.")
        if not valid_action(article.get("action", "none")):
            raise ValueError(f"Article {number} has an invalid action.")
    return ids, references


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("knowledge_base", type=Path)
    parser.add_argument("index", type=Path, nargs="?")
    parser.add_argument("--base", type=Path, help="Check for article ID collisions with built-in help")
    args = parser.parse_args()
    try:
        ids, references = read_kb(args.knowledge_base)
        if args.base and not ids.isdisjoint(read_kb(args.base)[0]):
            raise ValueError("Managed and built-in help share a normalized article ID.")
        if args.index is None:
            base = args.base or Path(__file__).resolve().parents[1] / "Resources/knowledge-base.json"
            if not ids.isdisjoint(read_kb(base)[0]):
                raise ValueError("Managed and built-in help share a normalized article ID.")
            print(f"Validated {len(ids)} managed articles against built-in help")
            return 0
        lines = args.index.read_text(encoding="utf-8-sig").splitlines()
        index = set()
        for number, line in enumerate(lines, start=1):
            if not line.strip():
                continue
            if not reference(line):
                raise ValueError(f"Index line {number} has an invalid reference.")
            index.add(key(line))
        if not index:
            raise ValueError("The index must contain at least one reference.")
    except (OSError, UnicodeError):
        parser.exit(2, "An input file is missing, unreadable or incorrectly encoded.\n")
    except ValueError as error:
        parser.exit(2, f"{error}\n")
    print(f"Covered {len(index & references)} of {len(index)} indexed references")
    return int(not index <= references)


if __name__ == "__main__":
    raise SystemExit(main())
