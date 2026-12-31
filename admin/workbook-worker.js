"use strict";
const workbookWorker = String.raw`
"use strict";

// This worker deals only with bounded ZIP byte streams. The document checks XML and relationships.
const MiB = 1024 * 1024;
const allowedPart = /^(?:\[Content_Types\]\.xml|_rels\/\.rels|docProps\/(?:app|core|custom)\.xml|xl\/(?:workbook|styles|sharedStrings)\.xml|xl\/_rels\/workbook\.xml\.rels|xl\/theme\/theme[1-9]\d{0,2}\.xml|xl\/worksheets\/sheet[1-9]\d{0,2}\.xml)$/;

const crcTable = Array.from({length: 256}, (_, value) => {
    for (let i = 0; i < 8; ++i) value = (value >>> 1) ^ (value & 1 ? 0xedb88320 : 0);
    return value;
});

async function unzip(buffer) {
    const view = new DataView(buffer);
    const bytes = new Uint8Array(buffer);
    const u16 = offset => view.getUint16(offset, true);
    const u32 = offset => view.getUint32(offset, true);
    const decoder = new TextDecoder("utf-8", {fatal: true});
    const reject = () => { throw Error("Invalid ZIP headers, lengths, or checksum."); };
    if (bytes.length > 10 * MiB || bytes.length < 22) reject();

    let end = bytes.length - 22;
    const earliest = Math.max(0, end - 65535);
    while (end >= earliest && (u32(end) !== 0x06054b50 || end + 22 + u16(end + 20) !== bytes.length)) --end;
    if (end < earliest || u16(end + 4) || u16(end + 6)) reject();
    const count = u16(end + 10);
    const central = u32(end + 16);
    if (!count || count > 1024 || u16(end + 8) !== count || central + u32(end + 12) !== end) reject();

    let cursor = central;
    let total = 0;
    const entries = new Map();
    for (let index = 0; index < count; ++index) {
        if (cursor + 46 > end || u32(cursor) !== 0x02014b50) reject();
        const flags = u16(cursor + 8), method = u16(cursor + 10), crc = u32(cursor + 16);
        const packed = u32(cursor + 20), size = u32(cursor + 24), offset = u32(cursor + 42);
        const nameSize = u16(cursor + 28), extra = u16(cursor + 30), comment = u16(cursor + 32);
        const next = cursor + 46 + nameSize + extra + comment;
        if (next > end || u16(cursor + 34) || flags & ~0x080e || ![0, 8].includes(method)
            || (method === 0 && packed !== size) || offset + 30 > central || u32(offset) !== 0x04034b50) reject();
        const name = decoder.decode(bytes.subarray(cursor + 46, cursor + 46 + nameSize));
        if (!allowedPart.test(name)) throw Error("Unsupported workbook part. Save a plain XLSX without links, tables, macros, or objects.");
        if (entries.has(name) || u16(offset + 6) !== flags || u16(offset + 8) !== method || u16(offset + 26) !== nameSize) reject();
        const start = offset + 30 + nameSize + u16(offset + 28), stop = start + packed;
        if (stop > central || decoder.decode(bytes.subarray(offset + 30, offset + 30 + nameSize)) !== name) reject();
        let localEnd = stop;
        if (flags & 8) {
            if (localEnd + 16 <= central && u32(localEnd) === 0x08074b50) localEnd += 4;
            if (localEnd + 12 > central || u32(localEnd) !== crc || u32(localEnd + 4) !== packed || u32(localEnd + 8) !== size) reject();
            localEnd += 12;
        } else if (u32(offset + 14) !== crc || u32(offset + 18) !== packed || u32(offset + 22) !== size) reject();
        total += size;
        if (size > 8 * MiB || total > 24 * MiB) throw Error("Workbook exceeds its expanded size limit.");
        entries.set(name, {method, crc, size, start, stop, offset, localEnd});
        cursor = next;
    }
    if (cursor !== end) reject();
    cursor = 0;
    for (const entry of [...entries.values()].sort((a, b) => a.offset - b.offset)) {
        if (cursor !== entry.offset) reject();
        cursor = entry.localEnd;
    }
    if (cursor !== central) reject();

    const parts = {};
    for (const [name, entry] of entries) {
        let contents = bytes.subarray(entry.start, entry.stop);
        if (entry.method === 8) {
            const reader = new Blob([contents]).stream().pipeThrough(new DecompressionStream("deflate-raw")).getReader();
            contents = new Uint8Array(entry.size);
            let used = 0;
            for (;;) {
                const {done, value} = await reader.read();
                if (done) break;
                if (used + value.length > entry.size) {
                    await reader.cancel();
                    reject();
                }
                contents.set(value, used);
                used += value.length;
            }
            if (used !== entry.size) reject();
        }
        let crc = 0xffffffff;
        for (const byte of contents) crc = (crc >>> 8) ^ crcTable[(crc ^ byte) & 255];
        if ((~crc >>> 0) !== entry.crc) reject();
        parts[name] = decoder.decode(contents);
    }
    return parts;
}

self.onmessage = async ({data}) => {
    try {
        self.postMessage({parts: await unzip(data)});
    } catch (error) {
        self.postMessage({error: error instanceof RangeError || error instanceof TypeError
            ? "Unreadable workbook archive or unsupported browser decompression." : error.message});
    }
};
`;
