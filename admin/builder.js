"use strict";

const get = id => document.getElementById(id);
function element(tag, text) {
    const node = document.createElement(tag);
    node.textContent = text;
    return node;
}
let sheets, cancelArchive, downloadJSON;
let operation = 0;
const fieldSelects = new Map();

function clearReview() {
    downloadJSON = null;
    get("download").disabled = true;
    get("review").hidden = true;
    get("next").hidden = true;
    get("copied").textContent = "";
}

function stop() {
    ++operation;
    cancelArchive?.();
    get("cancel").hidden = true;
    get("validate").disabled = false;
}

function setStatus(message) { get("status").textContent = message; }

function readArchive(buffer) {
    return new Promise((resolve, reject) => {
        const url = URL.createObjectURL(new Blob([workbookWorker], {type: "text/javascript"}));
        const current = new Worker(url);
        function finish(error, parts) {
            clearTimeout(timer);
            current.terminate();
            URL.revokeObjectURL(url);
            cancelArchive = null;
            if (error) reject(Error(error)); else resolve(parts);
        }
        const timer = setTimeout(() => finish("Workbook parsing exceeded the 12-second limit."), 12000);
        cancelArchive = () => finish("Workbook parsing canceled.");
        current.onmessage = ({data}) => finish(data.error, data.parts);
        current.onerror = () => finish("Could not start the offline workbook reader.");
        current.postMessage(buffer, [buffer]);
    });
}

async function loadFile(file) {
    stop();
    clearReview();
    get("setup").hidden = true;
    get("cancel").hidden = false;
    const started = operation;
    setStatus("Reading workbook…");
    const active = () => started === operation;
    try {
        if (!file || file.size < 1 || file.size > inputLimit) throw Error("Choose a file between 1 byte and 10 MiB.");
        if (!/\.(xlsx|csv)$/i.test(file.name)) throw Error("Choose an ordinary XLSX workbook or UTF-8 CSV.");
        const buffer = await file.arrayBuffer();
        if (!active()) return;
        if (/\.csv$/i.test(file.name)) {
            let text;
            try { text = new TextDecoder("utf-8", {fatal: true}).decode(buffer); }
            catch { throw Error("CSV must use UTF-8 encoding."); }
            sheets = new Map([["CSV", csvRows(text)]]);
        } else {
            const parsed = await readArchive(buffer);
            if (!active()) return;
            const deadline = performance.now() + 12000;
            const result = await workbookSheets(parsed, () => active() && performance.now() < deadline);
            if (!active()) return;
            if (!result) throw Error("Worksheet validation exceeded the 12-second limit.");
            sheets = result;
        }
        get("sheets").replaceChildren(...[...sheets.keys()].map(name => element("option", name)));
        if (sheets.has("Articles")) get("sheets").value = "Articles";
        get("header").value = 1;
        get("setup").hidden = false;
        setStatus("Workbook ready. Confirm the selected worksheet and columns.");
        remap();
        get("sheets").focus();
    } catch (error) {
        if (active()) setStatus(error.message);
    } finally {
        if (active()) get("cancel").hidden = true;
    }
}

function remap() {
    stop();
    clearReview();
    const rows = sheets.get(get("sheets").value);
    const header = get("header").valueAsNumber;
    const target = get("fields");
    target.replaceChildren();
    fieldSelects.clear();
    get("rows").textContent = "";
    try {
        if (!Number.isInteger(header) || header < 1 || header > rows.length) throw Error("Select a header row within this worksheet.");
        const {names, mapping, ambiguous} = mappedHeaders(rows, header);
        const count = rows.slice(header).filter(row => row.some(cell => !blank(cell.text))).length;
        get("rows").textContent = count + " nonblank rows below the header · " + names.length + " columns";
        get("mapping-detail").textContent = ambiguous
            ? "Several headings match a field. Choose the correct column before validating."
            : "Question and Solution are required. Select the corresponding columns below.";
        for (const [field, choices] of Object.entries(mappings)) {
            const label = element("label", choices[0] + (["question", "answer"].includes(field) ? " (required)" : ""));
            const select = element("select", "");
            select.id = "field-" + field;
            select.append(new Option("Unused", -1), ...names.map((name, index) =>
                new Option(columnLabel(index) + " · " + (name || "Untitled"), index)));
            select.value = mapping[field];
            select.addEventListener("change", () => { stop(); clearReview(); });
            label.append(select);
            target.append(label);
            fieldSelects.set(field, select);
        }
    } catch (error) {
        get("mapping-detail").textContent = error.message;
        get("validate").disabled = true;
    }
}

get("validate").addEventListener("click", async () => {
    stop();
    clearReview();
    get("validate").disabled = true;
    get("cancel").hidden = false;
    const started = operation;
    const active = () => started === operation;
    const deadline = performance.now() + 12000;
    const sheet = get("sheets").value;
    const mapping = Object.fromEntries([...fieldSelects].map(([field, select]) => [field, Number(select.value)]));
    setStatus("Validating…");
    try {
        const result = await convert(sheets.get(sheet), get("header").valueAsNumber, mapping, builtInIDs,
            () => active() && performance.now() < deadline);
        if (!active()) return;
        if (!result) throw Error("Validation exceeded the 12-second limit.");
        downloadJSON = result.json;
        get("summary").textContent = sheet + " · " + (result.errors
            ? result.errors + " errors. Correct them and import or remap again."
            : result.articles.length + " articles valid · " + result.bytes.toLocaleString() + " UTF-8 bytes.")
            + (result.warnings ? " Review " + result.warnings + " overlap warnings." : "")
            + (result.shared ? " " + result.shared + " shared KB references." : "");
        get("issues").replaceChildren(...result.messages.map(message => element("li", message)));
        get("preview").replaceChildren(...result.articles.slice(0, 10).map(article => {
            const row = document.createElement("tr");
            row.append(...[article.kbNumber || "—", article.question, article.answer].map(value => element("td", value)));
            return row;
        }));
        get("preview-wrap").hidden = !result.articles.length;
        get("download").disabled = !downloadJSON;
        get("next").hidden = !downloadJSON;
        get("review").hidden = false;
        setStatus(result.errors ? "Validation found errors." : "Validation complete. Review the articles before downloading.");
    } catch (error) {
        if (active()) setStatus(error.message);
    } finally {
        if (active()) stop();
    }
});

get("source").addEventListener("change", event => {
    const file = event.target.files[0];
    event.target.value = "";
    if (file) loadFile(file);
});
for (const event of ["dragover", "dragleave", "drop"]) {
    get("drop").addEventListener(event, action => {
        action.preventDefault();
        get("drop").classList.toggle("dragging", event === "dragover");
        if (event !== "drop") return;
        if (action.dataTransfer.files.length === 1) loadFile(action.dataTransfer.files[0]);
        else setStatus("Drop one workbook at a time.");
    });
}
get("sheets").addEventListener("change", remap);
get("header").addEventListener("change", remap);
get("cancel").addEventListener("click", () => {
    stop();
    clearReview();
    setStatus("Import or validation canceled.");
    (get("setup").hidden ? get("source") : get("validate")).focus();
});
get("download").addEventListener("click", () => {
    if (!downloadJSON) return;
    const url = URL.createObjectURL(new Blob([downloadJSON], {type: "application/json"}));
    const link = element("a", "");
    link.href = url;
    link.download = "managed-knowledge-base.json";
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
});
get("copy").addEventListener("click", async () => {
    try {
        await navigator.clipboard.writeText(get("command").textContent);
        get("copied").textContent = "Command copied.";
    } catch {
        get("copied").textContent = "Select the command above and copy it.";
    }
});
