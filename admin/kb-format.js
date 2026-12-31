"use strict";

const inputLimit = 10 * 1024 * 1024;
const outputLimit = 2_000_000;
const maxRows = 1001;
const maxColumns = 32;
const maxCell = 32767;
const spreadsheet = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
const officeRelationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
const packageRelationships = "http://schemas.openxmlformats.org/package/2006/relationships";
const contentTypes = "http://schemas.openxmlformats.org/package/2006/content-types";

const mappings = {
    kbNumber: ["KB Number", "kb", "kb no", "knowledge base number", "reference"],
    question: ["Question", "issue", "problem"],
    answer: ["Solution", "answer", "resolution"],
    aliases: ["Aliases", "alternate questions", "keywords"],
    id: ["Article ID", "id"],
    title: ["Title", "article title"],
    steps: ["Steps", "instructions"],
};
const columnLabel = index => index < 26 ? String.fromCharCode(65 + index) : "A" + String.fromCharCode(39 + index);
const referenceKey = value => value.replace(/[^A-Za-z0-9]/g, "").toUpperCase();
const questionKey = value => value.normalize("NFKC").toLowerCase().trim().replace(/\p{White_Space}+/gu, " ");
const overlapKey = value => questionKey(value).normalize("NFD").replace(/\p{M}|[’']/gu, "")
    .replace(/[^\p{L}\p{N}]+/gu, " ").trim() || questionKey(value);
const headerKey = value => questionKey(value).replace(/\s*\(optional\)$/, "").replace(/[^a-z0-9]/g, "");
const blank = value => !value || !/[^\p{White_Space}]/u.test(value);
const pause = () => new Promise(resolve => setTimeout(resolve, 0));

function csvRows(text) {
    const rows = [];
    let row = [], value = "", state = "start";
    const pushCell = () => {
        if (row.length >= maxColumns || value.length > maxCell) throw Error("CSV exceeds its column or cell limit.");
        row.push({text: value, literal: true});
        value = "";
        state = "start";
    };
    const pushRow = () => {
        if (rows.length >= maxRows) throw Error("CSV exceeds the 1,001-row limit.");
        pushCell();
        rows.push(row);
        row = [];
    };
    for (let i = 0; i < text.length; ++i) {
        const char = text[i];
        if (state === "quoted") {
            if (char === '"' && text[i + 1] === '"') { value += '"'; ++i; }
            else if (char === '"') state = "closed";
            else value += char;
        } else if (char === ",") pushCell();
        else if (char === "\r" || char === "\n") {
            if (char === "\r" && text[i + 1] === "\n") ++i;
            pushRow();
        } else if (char === '"' && state === "start") state = "quoted";
        else {
            if (char === '"' || state === "closed") throw Error("Invalid quoting at CSV row " + (rows.length + 1) + ".");
            value += char;
            state = "plain";
        }
        if (value.length > maxCell) throw Error("CSV cell exceeds its length limit.");
    }
    if (state === "quoted") throw Error("Unclosed quoted field at CSV row " + (rows.length + 1) + ".");
    if (row.length || value || state === "closed") pushRow();
    return rows;
}

function elements(node, name) {
    return [...node.children].filter(child => child.localName === name && child.namespaceURI === node.namespaceURI);
}

function xmlRoot(xml, name, namespace) {
    if (!xml || /<!\s*(?:DOCTYPE|ENTITY)/i.test(xml)) throw Error("Missing workbook XML or forbidden XML declaration.");
    let markup = 0;
    for (let index = xml.indexOf("<"); index >= 0; index = xml.indexOf("<", index + 1)) {
        if (++markup > 140000) throw Error("Workbook XML exceeds its markup limit.");
    }
    const document = new DOMParser().parseFromString(xml, "application/xml");
    const root = document.documentElement;
    if (document.getElementsByTagNameNS("*", "parsererror").length || root.localName !== name || root.namespaceURI !== namespace) {
        throw Error("Malformed or unsupported workbook XML.");
    }
    return root;
}

function related(root, parts, folder, kinds) {
    const result = new Map();
    for (const node of root.children) {
        const mode = node.getAttribute("TargetMode");
        const type = node.getAttribute("Type");
        const target = node.getAttribute("Target") || "";
        const id = node.getAttribute("Id");
        const path = target.startsWith("/") ? target.slice(1) : folder + target;
        const pattern = kinds[type];
        if (node.localName !== "Relationship" || node.namespaceURI !== packageRelationships
            || (mode && mode !== "Internal") || !id || result.has(id) || !pattern || !pattern.test(path)
            || !Object.hasOwn(parts, path)) throw Error("Workbook relationship is external, missing, or unsupported.");
        result.set(id, {path, type});
    }
    return result;
}

function stringCell(node) {
    if (!node) throw Error("Workbook has a missing text cell.");
    const pieces = [];
    for (const child of node.children) {
        if (child.namespaceURI !== spreadsheet) throw Error("Unsupported workbook text.");
        if (child.localName === "t") pieces.push(child.textContent);
        else if (child.localName === "r") {
            const runs = elements(child, "t");
            if (runs.length !== 1) throw Error("Unsupported workbook text run.");
            pieces.push(runs[0].textContent);
        } else if (!["rPh", "phoneticPr"].includes(child.localName)) throw Error("Unsupported workbook text.");
    }
    const value = pieces.join("").replace(/_x([0-9a-fA-F]{4})_/g, (_, hex) => String.fromCharCode(parseInt(hex, 16)));
    if (value.length > maxCell || /\p{Cs}/u.test(value)) throw Error("Invalid Unicode or oversized workbook cell.");
    return value;
}

function worksheetRows(root, shared, budget) {
    const supported = new Set(["sheetPr", "dimension", "sheetViews", "sheetFormatPr", "cols", "sheetData",
        "autoFilter", "mergeCells", "pageMargins", "pageSetup", "printOptions", "headerFooter", "sheetProtection"]);
    for (const child of root.children) {
        if (child.namespaceURI !== spreadsheet || !supported.has(child.localName)) {
            throw Error("Unsupported worksheet feature. Copy the values to a plain worksheet.");
        }
    }
    const [data, multiple] = elements(root, "sheetData");
    if (!data || multiple) throw Error("Workbook has invalid worksheet data.");
    const rows = [];
    for (const row of data.children) {
        const label = row.getAttribute("r") || "";
        const number = Number(label);
        if (row.localName !== "row" || row.namespaceURI !== spreadsheet || !/^[1-9]\d*$/.test(label)
            || number <= rows.length || number > maxRows) throw Error("Workbook has invalid rows or exceeds the 1,001-row limit.");
        while (rows.length < number) rows.push([]);
        const cells = rows[number - 1];
        for (const cell of row.children) {
            const match = /^([A-Z]{1,2})([1-9]\d*)$/.exec(cell.getAttribute("r") || "");
            const column = match && [...match[1]].reduce((acc, char) => acc * 26 + char.charCodeAt(0) - 64, 0) - 1;
            if (cell.localName !== "c" || cell.namespaceURI !== spreadsheet || !match || Number(match[2]) !== number
                || column >= maxColumns || cells[column] || --budget.cells < 0) throw Error("Invalid workbook cells or excessive columns or cells.");
            const position = "row " + number + ", column " + columnLabel(column);
            if (cell.getElementsByTagNameNS("*", "f").length) throw Error("Formula at " + position + ". Paste approved values as text.");
            const type = cell.getAttribute("t") || "n";
            const [v, extra] = elements(cell, "v");
            const [inline, extraInline] = elements(cell, "is");
            if (extra || extraInline || cell.children.length !== Number(!!v) + Number(!!inline)
                || !["s", "inlineStr", "str", "n", "b", "d", "e"].includes(type)
                || cell.hasAttribute("cm") || cell.hasAttribute("vm")) throw Error("Unsupported cell at " + position + ".");
            const raw = v?.textContent || "";
            let text = raw;
            if (type === "s") {
                if (!/^\d{1,6}$/.test(raw) || Number(raw) >= shared.length || inline) throw Error("Invalid text index at " + position + ".");
                text = shared[Number(raw)];
            } else if (type === "inlineStr") {
                if (v) throw Error("Invalid inline text at " + position + ".");
                text = stringCell(inline);
            } else if (inline || raw.length > maxCell) throw Error("Invalid cell at " + position + ".");
            cells[column] = {text, literal: type === "s" || type === "inlineStr"};
        }
    }
    return rows;
}

async function workbookSheets(parts, active) {
    const root = xmlRoot(parts["[Content_Types].xml"], "Types", contentTypes);
    for (const entry of root.children) {
        const type = entry.getAttribute("ContentType") || "";
        if (entry.namespaceURI !== contentTypes || !["Default", "Override"].includes(entry.localName)
            || /macro|activex|oleobject|external|binary|vba|encrypted|link|formula/i.test(type)) {
            throw Error("Unsupported workbook content type.");
        }
    }
    const rootRels = related(xmlRoot(parts["_rels/.rels"], "Relationships", packageRelationships), parts, "", {
        [officeRelationships + "/officeDocument"]: /^xl\/workbook\.xml$/,
        [officeRelationships + "/extended-properties"]: /^docProps\/app\.xml$/,
        [officeRelationships + "/custom-properties"]: /^docProps\/custom\.xml$/,
        [packageRelationships + "/metadata/core-properties"]: /^docProps\/core\.xml$/,
    });
    if ([...rootRels.values()].filter(rel => rel.path === "xl/workbook.xml").length !== 1) throw Error("Workbook root is missing.");
    const rels = related(xmlRoot(parts["xl/_rels/workbook.xml.rels"], "Relationships", packageRelationships), parts, "xl/", {
        [officeRelationships + "/worksheet"]: /^xl\/worksheets\/sheet[1-9]\d{0,2}\.xml$/,
        [officeRelationships + "/sharedStrings"]: /^xl\/sharedStrings\.xml$/,
        [officeRelationships + "/styles"]: /^xl\/styles\.xml$/,
        [officeRelationships + "/theme"]: /^xl\/theme\/theme[1-9]\d{0,2}\.xml$/,
    });
    const optionalXML = {
        "xl/styles.xml": ["styleSheet", spreadsheet],
        "docProps/core.xml": ["coreProperties", packageRelationships + "/metadata/core-properties"],
        "docProps/app.xml": ["Properties", officeRelationships + "/extended-properties"],
        "docProps/custom.xml": ["Properties", officeRelationships + "/custom-properties"],
    };
    for (const [path, xml] of Object.entries(parts)) {
        const format = optionalXML[path] || (path.startsWith("xl/theme/")
            ? ["theme", "http://schemas.openxmlformats.org/drawingml/2006/main"] : null);
        if (format) {
            await pause();
            if (!active()) return null;
            xmlRoot(xml, ...format);
        }
    }
    const workbook = xmlRoot(parts["xl/workbook.xml"], "workbook", spreadsheet);
    const workbookElements = new Set(["fileVersion", "fileSharing", "workbookPr", "workbookProtection",
        "bookViews", "sheets", "definedNames", "calcPr"]);
    if ([...workbook.children].some(child => child.namespaceURI !== spreadsheet || !workbookElements.has(child.localName))) {
        throw Error("Unsupported workbook features. Save a plain XLSX with cell values.");
    }
    if (workbook.getElementsByTagNameNS("*", "definedName").length
        || workbook.getElementsByTagNameNS("*", "externalReferences").length) throw Error("Named formulas and external references are unsupported.");
    const sheets = elements(workbook, "sheets");
    if (sheets.length !== 1 || !sheets[0].children.length || sheets[0].children.length > 16) {
        throw Error("Expected 1–16 worksheets.");
    }
    const shared = [];
    if (Object.hasOwn(parts, "xl/sharedStrings.xml")) {
        const table = xmlRoot(parts["xl/sharedStrings.xml"], "sst", spreadsheet);
        if (table.children.length > 40000) throw Error("Workbook exceeds its shared text limit.");
        for (const child of table.children) {
            if (child.localName !== "si" || child.namespaceURI !== spreadsheet) throw Error("Invalid shared text table.");
            shared.push(stringCell(child));
        }
    }
    const result = new Map(), paths = new Set(), names = new Set(), budget = {cells: 40000};
    for (const sheet of sheets[0].children) {
        await pause();
        if (!active()) return null;
        const name = sheet.getAttribute("name");
        const relatedSheet = rels.get(sheet.getAttributeNS(officeRelationships, "id"));
        if (sheet.localName !== "sheet" || sheet.namespaceURI !== spreadsheet || !name || name.length > 31
            || /[\p{Cc}\p{Cf}]/u.test(name) || names.has(name.toLowerCase())
            || !relatedSheet?.type.endsWith("/worksheet") || paths.has(relatedSheet.path)) throw Error("Invalid worksheet reference.");
        names.add(name.toLowerCase());
        paths.add(relatedSheet.path);
        try {
            result.set(name, worksheetRows(xmlRoot(parts[relatedSheet.path], "worksheet", spreadsheet), shared, budget));
        } catch (error) {
            throw Error("Sheet " + (paths.size) + ": " + error.message);
        }
    }
    if (Object.keys(parts).filter(path => path.startsWith("xl/worksheets/")).length !== paths.size) throw Error("Workbook has an unreferenced worksheet.");
    return result;
}

function mappedHeaders(rows, header) {
    const columns = Math.max(0, ...rows.map(row => row.length));
    const names = Array.from({length: columns}, (_, column) => rows[header - 1]?.[column]?.text || "");
    const keys = names.map(headerKey);
    const used = keys.filter(Boolean);
    if (new Set(used).size !== used.length) throw Error("Duplicate column headings. Rename the duplicates or select the correct header row.");
    const mapping = {};
    let ambiguous = false;
    for (const [field, options] of Object.entries(mappings)) {
        const matches = keys.flatMap((key, column) => options.map(headerKey).includes(key) ? [column] : []);
        mapping[field] = matches.length === 1 ? matches[0] : -1;
        ambiguous ||= matches.length > 1;
    }
    return {names, mapping, ambiguous};
}

function validText(input, limit, multiline = false) {
    return !blank(input) && [...input].length <= limit && !/\p{Cs}/u.test(input)
        && !/[\p{Cc}\p{Cf}]/u.test(multiline ? input.replace(/[\r\n\t]/g, "") : input);
}

async function convert(rows, header, mapping, base, active = () => true) {
    const selected = Object.values(mapping).filter(column => column >= 0);
    if (mapping.question < 0 || mapping.answer < 0 || new Set(selected).size !== selected.length) {
        throw Error("Map Question and Solution to unique columns. Use each column at most once.");
    }
    const ids = new Set(base.map(referenceKey));
    const questions = new Map(), references = new Map();
    const articles = [], messages = [];
    let errors = 0, warnings = 0, shared = 0;
    function report(level, row, field, message) {
        if (level === "Error") ++errors;
        if (level === "Warning") ++warnings;
        if (level === "Info") ++shared;
        const column = mapping[field];
        if (messages.length < 120) messages.push(level + " · Row " + row
            + (column >= 0 ? ", column " + columnLabel(column) : "") + " · " + message);
    }
    function track(index, key, row, field, label, level) {
        const first = index.get(key);
        if (first && first !== row) report(level, row, field, label + " (also row " + first + ").");
        else index.set(key, row);
    }
    for (let index = header; index < rows.length && active(); ++index) {
        const row = rows[index];
        const rowNumber = index + 1;
        if (index % 25 === 0) await pause();
        if (!row.some(cell => !blank(cell.text))) continue;
        const before = errors;
        const values = {};
        for (const field of Object.keys(mappings)) {
            const cell = row[mapping[field]];
            if (!cell || (blank(cell.text) && !["question", "answer"].includes(field))) continue;
            if (/^\s*=/.test(cell.text)) report("Error", rowNumber, field, "Formula-like content needs review. Paste approved text values.");
            if (!cell.literal) report("Error", rowNumber, field, "Use a text cell for this value. Review numeric IDs and dates before converting.");
            values[field] = cell.text;
        }
        const {question, answer, title, kbNumber} = values;
        for (const [field, value, limit, multiline] of [["question", question, 500, false], ["answer", answer, 4000, true],
            ["title", title, 200, false]]) {
            if ((field !== "title" || value != null) && !validText(value, limit, multiline)) {
                report("Error", rowNumber, field, "Text is missing, too long, or contains unsupported controls.");
            }
        }
        if (title == null && validText(question, 500) && [...question].length > 200) {
            report("Error", rowNumber, "title", "Questions over 200 scalars need a title.");
        }
        for (const field of ["id", "kbNumber"]) {
            if (values[field] != null && (values[field].length > 80 || /[^A-Za-z0-9_. -]/.test(values[field]) || !referenceKey(values[field]))) {
                report("Error", rowNumber, field, "Use 1–80 ASCII letters, digits, spaces, dots, dashes, or underscores, including a letter or digit.");
            }
        }
        const steps = values.steps?.split(/\r\n|\r|\n/).filter(value => !blank(value)) || [];
        const aliases = values.aliases?.split(";").map(value => value.replace(/^ +| +$/g, "")).filter(value => !blank(value)) || [];
        if (steps.length > 12 || steps.some(step => !validText(step, 1000, true))) report("Error", rowNumber, "steps", "Use up to 12 text steps of 1,000 scalars each.");
        if (aliases.length > 30 || aliases.some(alias => !validText(alias, 500))) report("Error", rowNumber, "aliases", "Use up to 30 text aliases of 500 scalars each.");
        if (errors !== before) continue;

        const canonical = questionKey(question);
        let id = values.id;
        if (!id) {
            const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(JSON.stringify([referenceKey(kbNumber || ""), canonical])));
            id = "managed-" + Array.from(new Uint8Array(digest).slice(0, 20), byte => byte.toString(16).padStart(2, "0")).join("");
        }
        if (ids.has(referenceKey(id))) report("Error", rowNumber, "id", "Article ID collides with another row or built-in help. Provide a unique Article ID.");
        ids.add(referenceKey(id));
        const comparableQuestion = overlapKey(question);
        track(questions, comparableQuestion, rowNumber, "question", "Question or alias overlaps", "Warning");
        const rowAliases = new Set();
        for (const alias of aliases) {
            const key = overlapKey(alias);
            if (key === comparableQuestion || rowAliases.has(key)) report("Warning", rowNumber, "aliases", "Alias repeats a question or alias in this row.");
            rowAliases.add(key);
            track(questions, key, rowNumber, "aliases", "Question or alias overlaps", "Warning");
        }
        if (kbNumber) track(references, referenceKey(kbNumber), rowNumber, "kbNumber", "Shared KB reference can offer a choice of articles", "Info");
        articles.push({id, ...(kbNumber && {kbNumber}), ...(title && {title}), question, answer,
            ...(aliases.length && {aliases}), ...(steps.length && {steps}), action: {type: "none"}});
    }
    if (!active()) return null;
    const json = JSON.stringify({schema: 1, articles});
    const bytes = new TextEncoder().encode(json).length;
    if ((!articles.length && !errors) || articles.length > 1000) { ++errors; messages.push("Error · Export requires 1–1,000 valid articles."); }
    if (bytes > outputLimit) { ++errors; messages.push("Error · JSON exceeds 2,000,000 UTF-8 bytes."); }
    return {json: errors ? null : json, articles, bytes, errors, warnings, shared, messages};
}
