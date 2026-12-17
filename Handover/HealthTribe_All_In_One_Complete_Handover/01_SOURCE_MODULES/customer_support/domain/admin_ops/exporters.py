"""Stdlib CSV, OOXML XLSX, PDF Summary, and JSON formatters with formula-injection neutralization (Python 3.9)."""
import csv
import io
import json
from typing import Any, Dict, List, Sequence, Tuple
from xml.sax.saxutils import escape as xml_escape
import zipfile


FORMULA_PREFIXES = ("=", "+", "-", "@", "\t", "\r")


def sanitize_spreadsheet_cell(value: Any) -> str:
    """Neutralize CSV/Excel formula injection (=, +, -, @, TAB, CR) cleanly."""
    if value is None:
        return ""
    s = str(value)
    if s and s[0] in FORMULA_PREFIXES:
        return "'" + s
    return s


def filter_columns(
    available_columns: Sequence[str],
    rows: Sequence[Dict[str, Any]],
    requested_columns: Sequence[str],
) -> Tuple[List[str], List[Dict[str, Any]]]:
    if requested_columns:
        cols = [c for c in requested_columns if c in available_columns]
        if not cols:
            cols = list(available_columns)
    else:
        cols = list(available_columns)
    filtered_rows = [{c: row.get(c, "") for c in cols} for row in rows]
    return cols, filtered_rows


def render_csv_bytes(columns: Sequence[str], rows: Sequence[Dict[str, Any]]) -> bytes:
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    writer.writerow([sanitize_spreadsheet_cell(c) for c in columns])
    for r in rows:
        writer.writerow([sanitize_spreadsheet_cell(r.get(c, "")) for c in columns])
    return buf.getvalue().encode("utf-8")


def _col_letter(idx_one_based: int) -> str:
    res = ""
    n = idx_one_based
    while n > 0:
        n, rem = divmod(n - 1, 26)
        res = chr(65 + rem) + res
    return res


def render_xlsx_bytes(
    columns: Sequence[str], rows: Sequence[Dict[str, Any]], *, sheet_title: str = "Export"
) -> bytes:
    """Build a valid minimal OOXML .xlsx ZIP workbook using stdlib zipfile only, with formula escaping."""
    sheet_rows: List[str] = []
    all_lines = [list(columns)] + [[sanitize_spreadsheet_cell(r.get(c, "")) for c in columns] for r in rows]
    for r_idx, row_vals in enumerate(all_lines, start=1):
        cells_xml: List[str] = []
        for c_idx, val in enumerate(row_vals, start=1):
            ref = f"{_col_letter(c_idx)}{r_idx}"
            safe_txt = xml_escape(sanitize_spreadsheet_cell(val))
            cells_xml.append(f'<c r="{ref}" t="inlineStr"><is><t>{safe_txt}</t></is></c>')
        sheet_rows.append(f'<row r="{r_idx}">{"".join(cells_xml)}</row>')

    sheet_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        f'<sheetData>{"".join(sheet_rows)}</sheetData>'
        "</worksheet>"
    )
    content_types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        "</Types>"
    )
    rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        "</Relationships>"
    )
    wb_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        f'<sheets><sheet name="{xml_escape(sheet_title[:28] or "Export")}" sheetId="1" r:id="rId1"/></sheets>'
        "</workbook>"
    )
    wb_rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
        "</Relationships>"
    )
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("[Content_Types].xml", content_types)
        zf.writestr("_rels/.rels", rels)
        zf.writestr("xl/workbook.xml", wb_xml)
        zf.writestr("xl/_rels/workbook.xml.rels", wb_rels)
        zf.writestr("xl/worksheets/sheet1.xml", sheet_xml)
    return out.getvalue()


def _pdf_escape(text: str) -> str:
    return text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def render_pdf_summary_bytes(
    *, title: str, meta: Dict[str, Any], columns: Sequence[str], rows: Sequence[Dict[str, Any]]
) -> bytes:
    """Render a complete multi-page %PDF-1.4 report with exact xref offsets using stdlib only (no row truncation)."""
    header_lines = [
        f"Health Tribe Customer Support Export: {title}",
        (
            f"Generated UTC: {meta.get('generated_at', '')} | Rows: {len(rows)} "
            f"| Completeness: {meta.get('completeness', 'COMPLETE')}"
        ),
        "Columns: " + ", ".join(columns),
        "------------------------------------------------------------",
    ]
    data_lines = [
        f"{idx}. " + " | ".join(f"{c}={str(r.get(c, ''))[:36]}" for c in columns[:6])
        for idx, r in enumerate(rows, start=1)
    ]
    all_lines = header_lines + data_lines
    lines_per_page = 48
    pages_chunks = [all_lines[i : i + lines_per_page] for i in range(0, max(1, len(all_lines)), lines_per_page)]
    if not pages_chunks:
        pages_chunks = [header_lines]

    # Object allocation:
    # 1: Catalog, 2: Pages, 3: Font
    # For each page p (0..P-1): page_obj_num = 4 + 2*p, content_obj_num = 5 + 2*p
    page_refs: List[str] = []
    page_objs: List[bytes] = []
    for p_idx, chunk in enumerate(pages_chunks):
        page_num = 4 + 2 * p_idx
        content_num = 5 + 2 * p_idx
        page_refs.append(f"{page_num} 0 R")
        stream_cmds = ["BT", "/F1 9 Tf", "36 760 Td", "13 TL"]
        for i, ln in enumerate(chunk):
            safe_ln = _pdf_escape(ln[:110])
            if i == 0:
                stream_cmds.append(f"({safe_ln}) Tj")
            else:
                stream_cmds.append(f"T* ({safe_ln}) Tj")
        stream_cmds.append("ET")
        stream_bytes = "\n".join(stream_cmds).encode("latin-1", errors="replace")
        page_objs.append(
            f"{page_num} 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents {content_num} 0 R >> endobj\n".encode(
                "ascii"
            )
        )
        page_objs.append(
            f"{content_num} 0 obj << /Length {len(stream_bytes)} >> stream\n".encode("ascii")
            + stream_bytes
            + b"\nendstream\nendobj\n"
        )

    objs: List[bytes] = [
        b"1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n",
        f"2 0 obj << /Type /Pages /Kids [{' '.join(page_refs)}] /Count {len(page_refs)} >> endobj\n".encode("ascii"),
        b"3 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj\n",
    ] + page_objs

    out = io.BytesIO()
    out.write(b"%PDF-1.4\n")
    offsets: List[int] = []
    for obj in objs:
        offsets.append(out.tell())
        out.write(obj)
    xref_pos = out.tell()
    out.write(f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode("ascii"))
    for off in offsets:
        out.write(f"{off:010d} 00000 n \n".encode("ascii"))
    out.write(
        f"trailer << /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n".encode("ascii")
    )
    return out.getvalue()


def render_json_bytes(
    *, dataset: str, meta: Dict[str, Any], columns: Sequence[str], rows: Sequence[Dict[str, Any]]
) -> bytes:
    payload = {
        "dataset": dataset,
        "meta": meta,
        "columns": list(columns),
        "rows": [{c: r.get(c, "") for c in columns} for r in rows],
    }
    return json.dumps(payload, indent=2, sort_keys=True).encode("utf-8")
