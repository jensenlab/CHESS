#!/usr/bin/env python3
"""Regenerate the synthetic spreadsheet fixtures in test/fixtures.

Every fixture keeps the layout of a vendor export (sheet names, header rows, key labels, wavelengths,
plate layout, kinetic time columns) and holds only invented content: each measured value is replaced
by a deterministic pseudo-random number, file paths and instrument names are neutral placeholders, and
the workbook metadata (creator, last modifier, company, manager, dates, local paths) is overwritten
with a fixed neutral value. The same applies to the BioSpa session log.

Usage (from the repository root, Python 3.8 or newer, standard library only):

    python3 CHESSParsers/test/make_fixtures.py            # rewrite the fixtures in place
    python3 CHESSParsers/test/make_fixtures.py --check    # only scan for leftover identifying content

The script rewrites the files in CHESSParsers/test/fixtures. Running it again produces identical bytes,
because every generated value depends only on the file name and the cell position, and keeps the order
of magnitude of the cell it replaces. A new fixture built from a real export can be put through the same
script before it is committed.

The built-in scan covers local paths, file names and reader serials. To scan for names of people, labs or
projects as well, list one regular expression per line in a text file kept outside the repository and set
CHESS_FIXTURE_DENYLIST to its path.
"""
import hashlib
import math
import os
import re
import sys
import zipfile
from pathlib import Path

FIXTURES = Path(__file__).resolve().parent / "fixtures"
NEUTRAL = "CHESS test fixture"
FIXED_DATE = "2020-01-01T09:00:00Z"
DATE_SERIAL = 43831  # 2020-01-01 as an Excel serial
TIME_SERIAL = 0.375  # 09:00:00

# Patterns that must not survive in any fixture (checked by --check and after every rewrite): local paths,
# protocol and experiment file names, user directories and reader serials. Names of people, labs and
# projects are not listed here; to scan for them, put one regular expression per line in a text file and
# set CHESS_FIXTURE_DENYLIST to its path.
DENYLIST_PATTERNS = [
    r"C:\\(?!fixture)", r"Users\\", r"Dropbox|Box ?Sync", r"\.xpt|\.prt", r"Experiments\\|Protocols\\",
    r"Take3 Trio \((?!0+\))",
]
if os.environ.get("CHESS_FIXTURE_DENYLIST"):
    DENYLIST_PATTERNS += [l.strip() for l in Path(os.environ["CHESS_FIXTURE_DENYLIST"]).read_text().splitlines() if l.strip()]
DENYLIST = re.compile("|".join(DENYLIST_PATTERNS), re.I)

# Sheet names to replace, as {old: new}. Fill in for a new fixture whose sheet names identify an experiment.
SHEET_RENAMES = {}


def unit(*key):
    """Deterministic number in [0, 1) from the given key parts."""
    h = hashlib.blake2b("|".join(map(str, key)).encode(), digest_size=8).digest()
    return int.from_bytes(h, "big") / 2.0**64


def sanitize_string(s):
    if re.match(r"^C:\\fixture\\", s):
        return s
    if re.match(r"^[A-Za-z]:\\", s):
        return r"C:\fixture\experiment" if s.lower().endswith(".xpt") else r"C:\fixture\protocol"
    s = re.sub(r"Take3 Trio \(\d+\)", "Take3 Trio (0000000)", s)
    for old, new in SHEET_RENAMES.items():
        s = s.replace(old, new)
    return s


# ---------------------------------------------------------------- workbook parts

def split_si(xml):
    return re.findall(r"<si>.*?</si>|<si/>", xml, re.S)


def sanitize_shared_strings(xml):
    def fix(m):
        body = m.group(0)
        texts = re.findall(r"<t[^>]*>(.*?)</t>", body, re.S)
        if len(texts) != 1:  # rich text or empty: sanitize each run in place
            return re.sub(r"(<t[^>]*>)(.*?)(</t>)", lambda g: g.group(1) + sanitize_string(g.group(2)) + g.group(3), body, flags=re.S)
        return re.sub(r"(<t[^>]*>)(.*?)(</t>)", lambda g: g.group(1) + sanitize_string(g.group(2)) + g.group(3), body, flags=re.S)
    return re.sub(r"<si>.*?</si>", fix, xml, flags=re.S)


def sanitize_workbook(xml):
    xml = re.sub(r"\s*<mc:AlternateContent.*?</mc:AlternateContent>", "", xml, flags=re.S)
    xml = re.sub(r"\s*<xr:revisionPtr[^>]*/>", "", xml)
    xml = re.sub(r"\s*<definedNames>.*?</definedNames>", "", xml, flags=re.S)
    for old, new in SHEET_RENAMES.items():
        xml = xml.replace(f'name="{old}"', f'name="{new}"')
    return xml


def core_xml():
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
        '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" '
        'xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
        f"<dc:creator>{NEUTRAL}</dc:creator><cp:lastModifiedBy>{NEUTRAL}</cp:lastModifiedBy>"
        f'<dcterms:created xsi:type="dcterms:W3CDTF">{FIXED_DATE}</dcterms:created>'
        f'<dcterms:modified xsi:type="dcterms:W3CDTF">{FIXED_DATE}</dcterms:modified>'
        "</cp:coreProperties>"
    )


def sanitize_app(xml):
    for old, new in SHEET_RENAMES.items():
        xml = xml.replace(old, new)
    xml = re.sub(r"<(Company|Manager)>.*?</\1>|<(Company|Manager)/>", "", xml)
    xml = re.sub(r"<TotalTime>.*?</TotalTime>", "", xml)
    xml = re.sub(r"(<Application>.*?</Application>)", r"\1<Manager>%s</Manager><Company>%s</Company>" % (NEUTRAL, NEUTRAL), xml)
    return xml


# ---------------------------------------------------------------- sheet values

def col_to_num(letters):
    n = 0
    for ch in letters:
        n = n * 26 + ord(ch) - 64
    return n


def date_style_ids(styles_xml):
    custom = {}
    for m in re.finditer(r'<numFmt numFmtId="(\d+)" formatCode="([^"]*)"', styles_xml):
        code = re.sub(r'"[^"]*"|\[[^\]]*\]|\\.', "", m.group(2))
        custom[int(m.group(1))] = bool(re.search(r"[hmsdy]", code, re.I)) and not re.search(r"E[+-]", code)
    cellxfs = re.search(r"<cellXfs[^>]*>(.*?)</cellXfs>", styles_xml, re.S)
    ids = set()
    if cellxfs:
        for idx, m in enumerate(re.finditer(r"<xf\b[^>]*?numFmtId=\"(\d+)\"", cellxfs.group(1))):
            nf = int(m.group(1))
            if 14 <= nf <= 22 or 45 <= nf <= 47 or custom.get(nf, False):
                ids.add(idx)
    return ids


CELL_RE = re.compile(r'<c r="([A-Z]+)(\d+)"([^>]*?)(?:/>|>(.*?)</c>)', re.S)


def parse_cells(sheet_xml, sst, date_ids):
    cells = {}
    for m in CELL_RE.finditer(sheet_xml):
        col, row, attrs, body = col_to_num(m.group(1)), int(m.group(2)), m.group(3), m.group(4) or ""
        t = re.search(r'\bt="(\w+)"', attrs)
        s = re.search(r'\bs="(\d+)"', attrs)
        v = re.search(r"<v>(.*?)</v>", body, re.S)
        has_f = "<f" in body
        kind, val = "empty", None
        if v is not None:
            if t and t.group(1) == "s":
                kind, val = "str", sst[int(v.group(1))]
            elif t and t.group(1) in ("str", "e", "b"):
                kind, val = "other", v.group(1)
            else:
                kind, val = "num", float(v.group(1))
        is_date = bool(s) and int(s.group(1)) in date_ids
        cells[(row, col)] = (kind, val, has_f, is_date)
    return cells


def classify(cells, sheet_name):
    labels = {v for (r, c), (k, v, _, _) in cells.items() if k == "str" and c == min(cc for _, cc in cells)}
    if sheet_name == "Blank Read":
        return "take3_blank"
    if re.match(r"^Sample Read #\d+$", sheet_name):
        return "take3_sample"
    if "Procedure Details" in labels:
        return "gen5"
    return "pivot"


def protected_cells(cells, kind, r0, c0):
    """Cells that carry structure (index headers, label columns, wavelengths) and must keep their value."""
    prot = set()
    rows = sorted({r for r, _ in cells})
    ncol = max(c for _, c in cells)

    def at(i, j):  # 1-based, relative to the used range
        return cells.get((r0 + i - 1, c0 + j - 1), ("empty", None, False, False))

    nrow = max(r for r, _ in cells) - r0 + 1
    if kind == "gen5":
        start = next(i for i in range(1, nrow + 1) if at(i, 1)[0] == "str" and at(i, 1)[1] == "Procedure Details")
        for i in range(start, nrow + 1):
            k1, k2, k3 = at(i, 1)[0], at(i, 2)[0], at(i, 3)
            if k1 == "empty" and k2 == "empty" and k3[0] == "num" and k3[1] == 1.0:
                n = 0
                j = 3
                while at(i, j)[0] == "num":
                    n += 1
                    j += 1
                for jj in range(1, ncol - c0 + 2):
                    prot.add((r0 + i - 1, c0 + jj - 1))
                labelcol = 3 + n
                for ii in range(i, nrow + 1):
                    prot.add((r0 + ii - 1, c0 + labelcol - 1))
            elif at(i, 2)[0] == "str" and at(i, 2)[1] == "Wavelength":
                for jj in range(1, ncol - c0 + 2):
                    prot.add((r0 + i - 1, c0 + jj - 1))
                for ii in range(i, nrow + 1):
                    prot.add((r0 + ii - 1, c0 + 1))
        return prot, start
    return prot, 1


def new_value(old, key, temp):
    if temp:
        return round(37.0 + 0.4 * (unit(*key) - 0.5), 1)
    if old == 0:
        return 0
    mag = 10.0 ** math.floor(math.log10(abs(old)))
    x = mag * (1.0 + 2.0 * unit(*key))
    if float(old).is_integer():
        return int(round(x))
    return float(f"{x:.3g}")


def fmt(x):
    return repr(x) if isinstance(x, float) else str(x)


def regenerate_sheet(sheet_xml, cells, kind, fname, sheet_idx):
    if not cells:
        return sheet_xml
    r0 = min(r for r, _ in cells)
    c0 = min(c for _, c in cells)
    prot, start = protected_cells(cells, kind, r0, c0)

    # header text above each numeric cell, to recognise temperature columns
    def header_above(r, c):
        for rr in range(r - 1, r0 - 1, -1):
            k, v, _, _ = cells.get((rr, c), ("empty", None, False, False))
            if k == "str":
                return v
        return ""

    take3 = {"take3_blank": None, "take3_sample": None}
    loc_col = None
    blank_from = 0
    slide_cols = []
    if kind == "take3_blank":
        for (r, c), (k, v, _, _) in cells.items():
            if k == "str" and v == "Location":
                loc_col, blank_from = c, r
                break
    if kind == "take3_sample":
        for (r, c), (k, v, _, _) in sorted(cells.items()):
            if k == "str" and re.match(r"^Slide \d+$", v):
                slide_cols.append(c)
                blank_from = blank_from or r

    out = {}
    for (r, c), (k, v, has_f, is_date) in cells.items():
        if k != "num" or has_f or is_date or (r, c) in prot:
            continue
        i = r - r0 + 1
        if kind == "gen5":
            if i < start:
                continue
            label = at_label(cells, r, r0, c0)
            temp = header_above(r, c).startswith("T°") or label == "Actual Temperature:"
        elif kind == "pivot":
            if r == r0 or c == c0:
                continue
            temp = False
        elif kind == "take3_blank":
            if loc_col is None or r <= blank_from or c == loc_col:
                continue
            temp = False
        else:  # take3_sample: only the two value columns after each slide letter column
            if not any(sc + 1 <= c <= sc + 2 for sc in slide_cols) or r <= blank_from:
                continue
            temp = False
        out[(r, c)] = new_value(v, (fname, sheet_idx, r, c), temp)

    def sub(m):
        col, row = col_to_num(m.group(1)), int(m.group(2))
        if (row, col) not in out:
            return m.group(0)
        return re.sub(r"<v>.*?</v>", "<v>%s</v>" % fmt(out[(row, col)]), m.group(0), count=1)

    return CELL_RE.sub(sub, sheet_xml)


def at_label(cells, r, r0, c0):
    k, v, _, _ = cells.get((r, c0), ("empty", None, False, False))
    return v if k == "str" else None


def fix_header_datetime(sheet_xml, cells):
    """Set the Date and Time header values (Gen5) to the fixed placeholder."""
    c0 = min(c for _, c in cells)
    for (r, c), (k, v, _, _) in cells.items():
        if c == c0 and k == "str" and v in ("Date", "Time"):
            serial = DATE_SERIAL if v == "Date" else TIME_SERIAL
            ref = re.compile(r'(<c r="%s%d"[^>]*>)<v>[^<]*</v>' % (num_to_col(c0 + 1), r))
            sheet_xml = ref.sub(lambda m: m.group(1) + "<v>%s</v>" % fmt(serial), sheet_xml, count=1)
    return sheet_xml


def num_to_col(n):
    s = ""
    while n:
        n, rem = divmod(n - 1, 26)
        s = chr(65 + rem) + s
    return s


def process_xlsx(path):
    with zipfile.ZipFile(path) as zin:
        names = zin.namelist()
        data = {n: zin.read(n) for n in names}
        infos = {n: zin.getinfo(n) for n in names}
    text = lambda n: data[n].decode("utf-8")
    sst_xml = text("xl/sharedStrings.xml") if "xl/sharedStrings.xml" in data else ""
    sst = [sanitize_string(re.sub(r"<[^>]+>", "", si)) for si in split_si(sst_xml)]
    sst_raw = [re.sub(r"<[^>]+>", "", si) for si in split_si(sst_xml)]
    wb = text("xl/workbook.xml")
    sheet_names = re.findall(r'<sheet name="([^"]*)"', wb)
    rels = dict(re.findall(r'<Relationship Id="(rId\d+)"[^>]*?Target="([^"]*)"', text("xl/_rels/workbook.xml.rels")))
    rels.update({a: b for b, a in re.findall(r'<Relationship [^>]*?Target="([^"]*)"[^>]*?Id="(rId\d+)"', text("xl/_rels/workbook.xml.rels"))})
    sheet_files = {}
    for m in re.finditer(r'<sheet name="([^"]*)"[^>]*?r:id="(rId\d+)"', wb):
        target = rels[m.group(2)]
        sheet_files[m.group(1)] = ("xl/" + target.lstrip("/")).replace("xl/xl/", "xl/")
    date_ids = date_style_ids(text("xl/styles.xml"))

    for idx, (sname, sfile) in enumerate(sheet_files.items()):
        sx = text(sfile)
        # structure is classified on the original strings; replaced strings keep the same labels
        cells = parse_cells(sx, sst_raw, date_ids)
        if not cells:
            continue
        kind = classify(cells, sname)
        sx = regenerate_sheet(sx, cells, kind, path.name, idx)
        if kind in ("gen5", "take3_blank", "take3_sample"):
            sx = fix_header_datetime(sx, cells)
        data[sfile] = sx.encode("utf-8")

    # shared strings: rewrite with sanitized text
    if sst_xml:
        data["xl/sharedStrings.xml"] = sanitize_shared_strings(sst_xml).encode("utf-8")
    data["xl/workbook.xml"] = sanitize_workbook(wb).encode("utf-8")
    data["docProps/core.xml"] = core_xml().encode("utf-8")
    if "docProps/app.xml" in data:
        data["docProps/app.xml"] = sanitize_app(text("docProps/app.xml")).encode("utf-8")
    if "docProps/custom.xml" in data:
        data["docProps/custom.xml"] = re.sub(r"<(vt:lpwstr|vt:lpstr)>[^<]*</\1>", r"<\1></\1>", text("docProps/custom.xml")).encode("utf-8")

    tmp = path.with_suffix(".tmp")
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as zout:
        for n in names:
            zi = zipfile.ZipInfo(n, date_time=(1980, 1, 1, 0, 0, 0))
            zi.compress_type = zipfile.ZIP_DEFLATED
            zout.writestr(zi, data[n])
    tmp.replace(path)


# ---------------------------------------------------------------- BioSpa session log

def process_ses(path):
    xml = path.read_text(encoding="utf-8")
    fname = path.name
    counter = {"n": 0}

    def series(tag, base, spread, lo=None):
        def sub(m):
            counter["n"] += 1
            v = float(m.group(1))
            if v == 0.0:  # unset sentinel entries stay as they are
                return m.group(0)
            x = base + spread * (unit(fname, tag, counter["n"]) - 0.5)
            return "<%s>%s</%s>" % (tag, repr(round(x, 2)), tag)
        return sub

    xml = re.sub(r"<DataSeriesTemp>([^<]*)</DataSeriesTemp>", series("DataSeriesTemp", 37.0, 0.6), xml)
    xml = re.sub(r"<DataSeriesHumidity>([^<]*)</DataSeriesHumidity>", series("DataSeriesHumidity", 80.0, 8.0), xml)
    xml = re.sub(r"<DataSeriesO2>([^<]*)</DataSeriesO2>", series("DataSeriesO2", 20.0, 0.6), xml)
    xml = re.sub(r"<DataSeriesCO2>([^<]*)</DataSeriesCO2>", series("DataSeriesCO2", 5.0, 0.4), xml)
    xml = re.sub(r"<SchedReferenceDateTime>[^<]*</SchedReferenceDateTime>", "<SchedReferenceDateTime>2020-01-01T09:00:00.0000000+00:00</SchedReferenceDateTime>", xml)
    xml = re.sub(r"<SchedChartEndDateTime>[^<]*</SchedChartEndDateTime>", "<SchedChartEndDateTime>2020-01-02T09:00:00.0000000+00:00</SchedChartEndDateTime>", xml)
    xml = re.sub(r"<SchedReferenceTimeSecs>[^<]*</SchedReferenceTimeSecs>", "<SchedReferenceTimeSecs>0</SchedReferenceTimeSecs>", xml)
    xml = re.sub(r"<SchedChartStartTime>[^<]*</SchedChartStartTime>", "<SchedChartStartTime>0</SchedChartStartTime>", xml)
    xml = re.sub(r"<ExperimentName>[^<]*</ExperimentName>", "<ExperimentName>synthetic_session</ExperimentName>", xml)
    path.write_text(xml, encoding="utf-8")


# ---------------------------------------------------------------- check

def leftovers():
    found = []
    for p in sorted(FIXTURES.iterdir()):
        if p.suffix == ".xlsx":
            with zipfile.ZipFile(p) as z:
                for n in z.namelist():
                    for m in DENYLIST.finditer(z.read(n).decode("utf-8", "replace")):
                        found.append((p.name, n, m.group(0)))
        elif p.suffix.lower() == ".ses":
            for m in DENYLIST.finditer(p.read_text(encoding="utf-8", errors="replace")):
                found.append((p.name, "-", m.group(0)))
    return found


def main():
    check_only = "--check" in sys.argv
    if not check_only:
        for p in sorted(FIXTURES.iterdir()):
            if p.suffix == ".xlsx":
                process_xlsx(p)
                print("rewrote", p.name)
            elif p.suffix.lower() == ".ses":
                process_ses(p)
                print("rewrote", p.name)
    bad = leftovers()
    for b in bad:
        print("leftover:", *b)
    if bad:
        sys.exit(1)
    print("no identifying content found")


if __name__ == "__main__":
    main()
