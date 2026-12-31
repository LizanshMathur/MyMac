# My Mac knowledge base

My Mac searches built-in help and optional managed help locally. A question can return both an article and an independent app result. An article can be opened by reference even when the app is absent.

## Schema 1

Each UTF-8 file contains `"schema": 1` and an `articles` array with 1–1,000 entries. The size limit is 2,000,000 bytes per file. Each article has an `id`, `question`, and `answer`. The optional `title` defaults to the question, so supply a title if the question exceeds the title limit. Keep text and array entries nonblank.

| Field | Limit |
| --- | --- |
| `id`, `kbNumber` | 1–80 ASCII letters, digits, spaces, hyphens, periods or underscores. Include a letter or digit. |
| `title`, `question`, `answer` | 200, 500 and 4,000 Unicode scalars respectively. |
| `steps` | Up to 12 strings of 1,000 scalars each. |
| `aliases` | Up to 30 alternate question phrases of 500 scalars each. |
| `installAliases` | Up to 20 app names of 120 scalars each. Set on installation guidance so a negated installation request can prompt clarification. |
| `action` | Optional read-only action. The default is `none`. |

Reference matching ignores case and punctuation. My Mac checks normalized article IDs first, then shared KB numbers. A shared `kbNumber` can return several issues. A normalized article ID must be unique across both files. An invalid or conflicting managed addition leaves built-in help, app checks, and support available and displays a warning.

## App actions and aliases

| Article action | Result |
| --- | --- |
| `{"type":"checkApp","bundleID":"org.example.writer"}` | Runs an exact-ID local check, including any configured paths and matching discovered copies. |
| `{"type":"checkCopies","bundleID":"org.example.writer"}` | Opens the same scoped check with a copy-oriented button. Any check shows duplicate groups when they exist. |
| `{"type":"chooseApp"}` | Lets the user select a configured or discovered app by bundle ID. |
| `{"type":"none"}` | Shows the article without an app action. |

Checks require a dot-separated bundle ID of up to 255 ASCII characters. Each component contains letters, digits, or hyphens. Action objects allow only the fields shown. The legacy strings `installChrome`, `checkPhotoshop`, `chooseApp`, and `none` remain valid.

The fictional Example Writer is configured entirely in JSON. Its article checks `org.example.writer`. Its managed target supplies the aliases `Atelier Écriture` and `Writing Desk`. App search matches names and aliases on whole words or phrases. A shared alias offers a choice of bundle IDs. A readable discovered copy is checkable without a managed target. Approval still depends on the exact configured path and bundle ID. [Example help import](../Resources/knowledge-base.import.example.json) · [Example managed targets](../Resources/managed-targets.example.json)

Use **Request review of this copy** to select a particular installation. The editable summary includes that copy and up to five other observed copies of the same ID. It reports the installation outcome as unknown. [Runtime configuration](RUNTIME_CONFIGURATION.md)

## Validate before staging

The [offline KB Builder and Excel template](KNOWLEDGE_BASE_ADMIN.md) provide a three-column authoring flow and validate generated schema 1 content against the release's built-in article IDs. To check a managed file without an independent index, run `python3 scripts/check-kb.py /path/to/managed-knowledge-base.json`.

Create an index text file with one expected article ID or KB number per line. Run the optional Python 3 tool to validate the file, check its index coverage and detect normalized ID collisions with built-in help. The tool reports issue locations by number and coverage by count.

```sh
python3 scripts/check-kb.py help.json index.txt --base Resources/knowledge-base.json
```
