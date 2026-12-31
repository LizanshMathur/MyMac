import assert from "node:assert/strict";
import {spawn, spawnSync} from "node:child_process";
import {constants} from "node:fs";
import {access, mkdir, mkdtemp, readdir, readFile, rm, writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {resolve, join} from "node:path";
import {setTimeout as sleep} from "node:timers/promises";
import {fileURLToPath, pathToFileURL} from "node:url";

process.chdir(fileURLToPath(new URL("../", import.meta.url)));
const directory = await mkdtemp(join(tmpdir(), "mymac-builder-"));
const chrome = process.env.MYMAC_CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const screenshots = process.env.MYMAC_KB_SCREENSHOTS;
const args = [
    "--headless", "--remote-debugging-pipe", "--disable-background-networking", "--disable-component-update",
    "--disable-sync", "--no-first-run", "--no-default-browser-check", "--window-size=1130,950",
    "--user-data-dir=" + join(directory, "browser"), "about:blank",
];

let browser, closed;
try {
    try {
        await access(chrome, constants.X_OK);
    } catch {
        throw Error("Browser unavailable: expected an executable Chrome or Chromium. Set MYMAC_CHROME to its path.");
    }
    browser = spawn(chrome, args, {stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"]});
    closed = new Promise(resolve => browser.once("close", resolve));
    const input = browser.stdio[3], output = browser.stdio[4];
    const pending = new Map(), requests = [], browserErrors = [];
    let sequence = 0, waiting = "", failure;
    function fail(error) {
        if (failure) return;
        failure = error;
        for (const callback of pending.values()) callback(error);
        pending.clear();
    }
    browser.on("error", error => fail(Error("Browser unavailable: launch failed (" + error.code + ").")));
    browser.once("exit", (code, signal) => fail(Error("Browser exited before the integration test completed (" + (signal ?? "status " + code) + ").")));
    for (const pipe of [input, output]) {
        pipe?.on("error", error => {
            // A broken command pipe is also reported by the child exit or spawn error.
            if (error.code !== "EPIPE") fail(Error("Browser debugging pipe failed (" + error.code + ")."));
        });
    }
    output?.setEncoding("utf8");
    output?.on("data", chunk => {
        waiting += chunk;
        const messages = waiting.split("\0");
        waiting = messages.pop();
        for (const raw of messages) {
            const reply = JSON.parse(raw);
            if (reply.id) {
                const callback = pending.get(reply.id);
                pending.delete(reply.id);
                callback?.(reply.error ? Error(reply.error.message) : null, reply.result);
            } else if (reply.method === "Network.requestWillBeSent") {
                requests.push(reply.params.request.url);
            } else if (reply.method === "Runtime.exceptionThrown") {
                browserErrors.push(reply.params.exceptionDetails);
            }
        }
    });
    const send = (method, params = {}, sessionId) => new Promise((accept, reject) => {
        if (failure) { reject(failure); return; }
        const id = ++sequence;
        const timer = setTimeout(() => { pending.delete(id); reject(Error("Browser timeout " + method)); }, 15000);
        pending.set(id, (error, value) => {
            clearTimeout(timer);
            if (error) reject(error); else accept(value);
        });
        input?.write(JSON.stringify({id, method, params, sessionId}) + "\0");
    });

    const fixtureCode = String.raw`
import pathlib, sys, zipfile
from xml.etree import ElementTree as ET
root = pathlib.Path(sys.argv[1])
source = pathlib.Path("admin/MyMac-KB-Template.xlsx")
with zipfile.ZipFile(source) as z:
    original = {name: z.read(name) for name in z.namelist()}
sheet = "xl/worksheets/sheet2.xml"
shared = {**original}
original_cell = b'<c r="A2" s="2" t="inlineStr"><is><t xml:space="preserve">KB-1001</t></is></c>'
assert original_cell in shared[sheet]
shared[sheet] = shared[sheet].replace(original_cell, b'<c r="A2" s="2" t="s"><v>0</v></c>')
shared["xl/sharedStrings.xml"] = (b'<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
                                 b'<si><r><t>KB-</t></r><r><t>1001</t></r></si></sst>')
assert len(original) == 7 and b"macro" not in b"".join(original.values()).lower()
ns = {"s": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}
assert [s.get("name") for s in ET.fromstring(original["xl/workbook.xml"]).findall(".//s:sheet", ns)] == ["Instructions", "Articles"]
assert b'numFmtId="49"' in original["xl/styles.xml"] and b'width="60"' in original[sheet]
for name, parts in {
    "compressed": original,
    "shared-text": shared,
    "formula": {**original, sheet: original[sheet].replace(b'<is><t xml:space="preserve">KB-1001</t></is>', b'<f>1+1</f><v>2</v>')},
    "numeric": {**original, sheet: original[sheet].replace(b't="inlineStr"><is><t xml:space="preserve">KB-1001</t></is>', b't="n"><v>1001</v>')},
    "external": {**original, "_rels/.rels": original["_rels/.rels"].replace(b'Target="xl/workbook.xml"', b'TargetMode="External" Target="https://example.invalid/workbook"')},
    "macro": {**original, "xl/vbaProject.bin": b"Fictional unsupported workbook part"},
    "expand": {**original, "xl/styles.xml": b" " * (8 * 1024 * 1024 + 1)},
    "entity": {**original, sheet: original[sheet].replace(b'<worksheet ', b'<!DOCTYPE worksheet [<!ENTITY bad "bad">]><worksheet ')},
}.items():
    with zipfile.ZipFile(root / (name + ".xlsx"), "w", zipfile.ZIP_DEFLATED) as target:
        for part, data in parts.items():
            target.writestr(part, data)
(root / "broken.xlsx").write_bytes(b"PK malformed fixture")
(root / "bad-utf8.csv").write_bytes(b"Question,Solution\nBad,\xff")
`;
    const fixtures = spawnSync("python3", ["-c", fixtureCode, directory], {encoding: "utf8"});
    assert.equal(fixtures.status, 0, fixtures.stderr);
    const fixtureCSV = join(directory, "mapped.csv");
    await writeFile(fixtureCSV, "\ufeffPrepared for pilot\r\nAnswer,Really the issue,KB,Aliases,Article ID,Title,Steps\r\n"
        + '"Step one, with café 🚀\nStep two, <img src=x onerror=alert(1)>",VPN pilot error,00123,VPN pilot down;duplicate alias,,,Check cable\n'
        + '"Reconnect Wi-Fi",Can’t connect,00123,duplicate alias,,,,\n'.replace(",,,,\n", ",,,\n"));
    const bad = join(directory, "bad.csv");
    await writeFile(bad, "Question,Solution,Article ID\nFirst,Answer,KB_MAC.001\nOnly Question,,\n");

    const {targetId} = await send("Target.createTarget", {url: "about:blank"});
    const {sessionId} = await send("Target.attachToTarget", {targetId, flatten: true});
    const call = (method, params) => send(method, params, sessionId);
    const evaluate = async expression => {
        const value = await call("Runtime.evaluate", {expression, awaitPromise: true, returnByValue: true});
        assert.equal(value.exceptionDetails, undefined, JSON.stringify(value.exceptionDetails));
        return value.result.value;
    };
    const until = async expression => {
        for (let i = 0; i < 160; ++i) {
            if (await evaluate(expression)) return;
            await sleep(50);
        }
        throw Error("Browser state timed out. " + await evaluate('document.querySelector("#status").textContent'));
    };
    await call("Network.enable");
    await call("Runtime.enable");
    await call("Network.setBlockedURLs", {urls: ["http://*", "https://*"]});
    await send("Browser.setDownloadBehavior", {behavior: "allow", downloadPath: directory});
    await call("Page.navigate", {url: pathToFileURL(resolve("admin/index.html")).href});
    await until("typeof convert === 'function' && document.readyState === 'complete'");

    async function load(file, condition) {
        const {root} = await call("DOM.getDocument");
        const {nodeId} = await call("DOM.querySelector", {nodeId: root.nodeId, selector: "#source"});
        await call("DOM.setFileInputFiles", {nodeId, files: [resolve(file)]});
        await until(condition);
    }
    async function screenshot(name) {
        if (!screenshots) return;
        await mkdir(screenshots, {recursive: true});
        const {data} = await call("Page.captureScreenshot", {format: "png"});
        await writeFile(join(screenshots, name + ".png"), Buffer.from(data, "base64"));
    }
    const ready = '!document.querySelector("#setup").hidden';
    const reviewed = '!document.querySelector("#review").hidden';
    const enabled = '!document.querySelector("#download").disabled';
    const status = 'document.querySelector("#status").textContent';
    await load("admin/MyMac-KB-Template.xlsx", ready);
    assert.equal(await evaluate('document.querySelector("#sheets").value'), "Articles");
    await screenshot("02-import-and-mapping");
    await evaluate('document.querySelector("#validate").click()');
    await until(reviewed);
    assert(await evaluate(enabled));
    assert.match(await evaluate('document.querySelector("#summary").textContent'), /3 articles valid/);
    await evaluate('document.querySelector("#review").scrollIntoView()');
    await screenshot("03-verified-export");
    const sample = await evaluate("downloadJSON");
    await evaluate('document.querySelector("#download").click()');
    const saved = join(directory, "managed-knowledge-base.json");
    for (let i = 0; i < 80; ++i) {
        const bytes = await readFile(saved, "utf8").catch(() => "");
        if (bytes === sample) break;
        await sleep(50);
    }
    assert.equal(await readFile(saved, "utf8"), sample);
    if (process.env.MYMAC_KB_SAMPLE) await writeFile(process.env.MYMAC_KB_SAMPLE, sample, {mode: 0o600});
    const parity = spawnSync("python3", ["scripts/check-kb.py", saved], {encoding: "utf8"});
    assert.equal(parity.status, 0, parity.stderr);

    for (const file of [join(directory, "compressed.xlsx"), join(directory, "shared-text.xlsx"), "admin/MyMac-KB-Template.csv"]) {
        await load(file, ready);
        await evaluate('document.querySelector("#validate").click()');
        await until(reviewed);
        assert.equal(await evaluate("downloadJSON"), sample);
    }

    await load(fixtureCSV, ready);
    await evaluate(`
        get("header").value = 2; get("header").dispatchEvent(new Event("change"));
        get("field-question").value = 1; get("validate").click();
    `);
    await until(reviewed);
    assert(await evaluate(enabled));
    const mapped = JSON.parse(await evaluate("downloadJSON")).articles;
    assert.equal(mapped[0].kbNumber, "00123");
    assert.equal(mapped[0].answer, "Step one, with café 🚀\nStep two, <img src=x onerror=alert(1)>");
    assert.equal(await evaluate('document.querySelectorAll("#preview img").length'), 0);
    assert.match(await evaluate('get("summary").textContent'), /1 overlap warnings.*1 shared KB references/);

    await load(bad, ready);
    await evaluate('get("validate").click()');
    await until(reviewed);
    assert.equal(await evaluate(enabled), false);
    assert.match(await evaluate('get("issues").textContent'), /collides.*Text is missing/s);
    for (const [file, pattern] of [
        ["formula.xlsx", /Formula at row 2/], ["external.xlsx", /relationship is external/],
        ["macro.xlsx", /Unsupported workbook part/], ["expand.xlsx", /expanded size limit/],
        ["entity.xlsx", /forbidden XML/], ["broken.xlsx", /Invalid ZIP/], ["bad-utf8.csv", /UTF-8/],
    ]) {
        await load(join(directory, file), status + " !== 'Reading workbook…' && get('setup').hidden");
        assert.match(await evaluate(status), pattern);
        assert.equal(await evaluate(enabled), false);
    }
    await load(join(directory, "numeric.xlsx"), ready);
    await evaluate('get("validate").click()');
    await until(reviewed);
    assert.equal(await evaluate(enabled), false);
    assert.match(await evaluate('get("issues").textContent'), /Use a text cell/);

    const details = await evaluate(`(async () => {
        const testRows = [["KB","Issue","Solution"], ["00123","Update plan","élan"], ["00123","Other question","second"]];
        const asCells = rows => rows.map(row => row.map(text => ({text, literal:true})));
        const map = {kbNumber:0, question:1, answer:2};
        const normal = await convert(asCells(testRows), 1, map, []);
        const changed = await convert(asCells([testRows[0], testRows[2], ["00123","Update plan","edited"]]), 1, map, []);
        const duplicate = await convert(asCells([...testRows, testRows[1]]), 1, map, []);
        const control = await convert(asCells([testRows[0], ["AB","zero\\u202Ewidth","answer"]]), 1, map, []);
        const articleRows = Array.from({length: 500}, (_, i) => ["", "Example "+i, "😀".repeat(997)]);
        let candidate = await convert(asCells([testRows[0], ...articleRows]), 1, map, []);
        const difference = 2000000 - candidate.bytes;
        let remaining = Math.abs(difference);
        for (const row of articleRows) {
            const count = Math.min(remaining, difference > 0 ? 3003 : Math.floor(row[2].length / 2));
            row[2] = difference > 0 ? row[2] + "a".repeat(count) : row[2].slice(count * 2) + "a".repeat(count * 3);
            remaining -= count;
            if (!remaining) break;
        }
        const exact = await convert(asCells([testRows[0], ...articleRows]), 1, map, []);
        articleRows.at(-1)[2] += "a";
        const oversize = await convert(asCells([testRows[0], ...articleRows]), 1, map, []);
        let duplicateHeaders;
        try { mappedHeaders(asCells([["KB","kb"]]), 1); } catch { duplicateHeaders = true; }
        return [normal.articles[0].id === changed.articles[1].id, normal.shared, duplicate.errors, control.errors,
                exact.bytes, !!exact.json, oversize.bytes, !oversize.json, duplicateHeaders];
    })()`);
    assert.deepEqual(details, [true, 1, 1, 1, 2000000, true, 2000001, true, true]);
    assert.equal(browserErrors.length, 0, JSON.stringify(browserErrors));
    assert.deepEqual(requests.filter(url => /^https?:/i.test(url)), []);
    console.log("PASS: offline browser workbook, CSV, DOM safety, download, parser rejection, normalized IDs, UTF-8 limits, and Python parity.");

    const negativeTemp = join(directory, "negative-launch");
    const exiting = join(directory, "exiting-browser");
    const invalidInterpreter = join(directory, "invalid-browser-interpreter");
    await mkdir(negativeTemp);
    await writeFile(exiting, "#!/bin/sh\nexit 47\n", {mode: 0o700});
    await writeFile(invalidInterpreter, "#!/mymac-nonexistent-test-interpreter\n", {mode: 0o700});
    for (const [executable, diagnostic] of [
        [join(directory, "missing-browser"), /Browser unavailable: expected an executable/],
        [invalidInterpreter, /Browser unavailable: launch failed/],
        [exiting, /Browser exited before the integration test completed \(status 47\)/],
    ]) {
        const attempt = spawnSync(process.execPath, [fileURLToPath(import.meta.url)], {
            env: {...process.env, MYMAC_CHROME: executable, TMPDIR: negativeTemp},
            encoding: "utf8", timeout: 5000,
        });
        assert.ifError(attempt.error);
        assert.equal(attempt.status, 1, attempt.stderr);
        assert.match(attempt.stderr, diagnostic);
        assert.deepEqual(await readdir(negativeTemp), []);
    }
    console.log("PASS: missing, unlaunchable and early-exiting browsers return explicit errors and remove their temporary profiles.");
} finally {
    let stopTimer;
    try {
        if (browser?.pid && browser.exitCode === null && browser.signalCode === null) {
            browser.kill();
            stopTimer = setTimeout(() => browser.kill("SIGKILL"), 2000);
        }
        browser?.stdio[3]?.destroy();
        browser?.stdio[4]?.destroy();
        await closed;
    } finally {
        clearTimeout(stopTimer);
        await rm(directory, {force: true, recursive: true});
    }
}
