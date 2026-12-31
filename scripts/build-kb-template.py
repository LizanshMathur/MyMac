#!/usr/bin/env python3
"""Reproduce the fictional MyMac workbook and its offline validator's built-in ID list."""

import csv
import json
from pathlib import Path
from xml.sax.saxutils import escape
from zipfile import ZipFile, ZipInfo, ZIP_STORED

ROOT = Path(__file__).resolve().parents[1]
ADMIN = ROOT / "admin"
SHEET = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
PACKAGE_REL = "http://schemas.openxmlformats.org/package/2006/relationships"
TYPES = "http://schemas.openxmlformats.org/package/2006/content-types"

HEADERS = ["KB Number", "Question", "Solution", "Aliases", "Article ID", "Title", "Steps"]
ROWS = [
    ["KB-1001", "VPN not connecting",
     "Verify internet access, open the approved VPN client and note the exact error.\nContact IT if the approved steps do not resolve it.",
     "VPN not working; Cannot connect to VPN"],
    ["KB-1002", "Outlook not opening", "Follow the organization’s approved Outlook troubleshooting procedure.",
     "Outlook won’t open"],
    ["KB-1003", "How do I install an approved app?", "Open your organization’s approved software portal.",
     "Install software"],
]


def worksheet(rows, widths, formatted_ids=()):
    columns = "".join(
        f'<col min="{i}" max="{i}" width="{width}" customWidth="1" style="{2 if i in formatted_ids else 3}"/>'
        for i, width in enumerate(widths, 1)
    )
    contents = []
    for number, row in enumerate(rows, 1):
        cells = "".join(
            f'<c r="{chr(65 + column)}{number}" s="{1 if number == 1 else 2 if column + 1 in formatted_ids else 3}"'
            f' t="inlineStr"><is><t xml:space="preserve">{escape(value)}</t></is></c>'
            for column, value in enumerate(row)
        )
        height = 27 if number == 1 else 49
        contents.append(f'<row r="{number}" ht="{height}" customHeight="1">{cells}</row>')
    return (f'<worksheet xmlns="{SHEET}"><sheetViews><sheetView workbookViewId="0">'
            '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
            '</sheetView></sheetViews>'
            f'<cols>{columns}</cols><sheetData>{"".join(contents)}</sheetData></worksheet>')


def relationships(entries):
    nodes = "".join(f'<Relationship Id="rId{index}" Type="{REL}/{kind}" Target="{target}"/>'
                    for index, (kind, target) in enumerate(entries, 1))
    return f'<Relationships xmlns="{PACKAGE_REL}">{nodes}</Relationships>'


def main():
    instructions = [
        ["MyMac Knowledge Base", "Enter one approved question and solution per row on Articles."],
        ["Start with these three columns", "KB Number (recommended), Question, Solution. Replace all examples."],
        ["Article ID and KB Number", "Keep these columns formatted as Text before entering values. A text value such as 00123 keeps its leading zeros. A shared KB Number may refer to several questions."],
        ["Multiline text", "Use an in-cell line break for multiple paragraphs in Solution and one step per line in Steps."],
        ["Optional columns", "Separate aliases with semicolons. Provide a title if the question exceeds 200 characters. A blank Article ID generates a stable ID."],
        ["Ready to import", "Save as an ordinary XLSX, or export the Articles sheet as CSV UTF-8. Paste values as text if copying a formula-based list. Review data before importing."],
    ]
    workbook = f'''<workbook xmlns="{SHEET}" xmlns:r="{REL}"><bookViews><workbookView activeTab="0"/></bookViews><sheets>
    <sheet name="Instructions" sheetId="1" r:id="rId1"/><sheet name="Articles" sheetId="2" r:id="rId2"/>
    </sheets></workbook>'''
    styles = f'''<styleSheet xmlns="{SHEET}">
    <fonts count="2"><font><sz val="11"/><name val="Aptos"/></font><font><b/><color rgb="FFFFFFFF"/><sz val="11"/><name val="Aptos"/></font></fonts>
    <fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF173D55"/><bgColor indexed="64"/></patternFill></fill></fills>
    <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
    <cellXfs count="4"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
    <xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/>
    <xf numFmtId="49" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"><alignment vertical="top"/></xf>
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf></cellXfs>
    <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>'''
    overrides = {"xl/workbook.xml": "sheet.main", "xl/worksheets/sheet1.xml": "worksheet",
                 "xl/worksheets/sheet2.xml": "worksheet", "xl/styles.xml": "styles"}
    nodes = "".join(f'<Override PartName="/{name}" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.{kind}+xml"/>'
                    for name, kind in overrides.items())
    parts = {
        "[Content_Types].xml": f'<Types xmlns="{TYPES}"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
                              f'<Default Extension="xml" ContentType="application/xml"/>{nodes}</Types>',
        "_rels/.rels": relationships([("officeDocument", "xl/workbook.xml")]),
        "xl/workbook.xml": workbook,
        "xl/_rels/workbook.xml.rels": relationships([("worksheet", "worksheets/sheet1.xml"),
                                                      ("worksheet", "worksheets/sheet2.xml"), ("styles", "styles.xml")]),
        "xl/worksheets/sheet1.xml": worksheet(instructions, [33, 100]),
        "xl/worksheets/sheet2.xml": worksheet([HEADERS, *ROWS], [18, 38, 60, 36, 20, 28, 36], (1, 5)),
        "xl/styles.xml": styles,
    }
    with ZipFile(ADMIN / "MyMac-KB-Template.xlsx", "w") as workbook_zip:
        for name, xml in sorted(parts.items()):
            workbook_zip.writestr(ZipInfo(name), '<?xml version="1.0" encoding="UTF-8"?>\n' + xml, ZIP_STORED)
    with (ADMIN / "MyMac-KB-Template.csv").open("w", encoding="utf-8", newline="") as output:
        writer = csv.writer(output, lineterminator="\n")
        writer.writerow(HEADERS)
        writer.writerows([*row, *([""] * (len(HEADERS) - len(row)))] for row in ROWS)
    base = json.loads((ROOT / "Resources/knowledge-base.json").read_text(encoding="utf-8"))
    ids = [article["id"] for article in base["articles"]]
    (ADMIN / "built-in-ids.js").write_text('"use strict";\nconst builtInIDs = ' + json.dumps(ids) + ';\n', encoding="utf-8")


if __name__ == "__main__":
    main()
