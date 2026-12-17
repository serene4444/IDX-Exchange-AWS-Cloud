"""Week 12: build the capstone's seed data from the raw rets_property dump, without any PII.

Data minimization instead of cleanup: PropertyLite only needs 7 columns, and none of them
identify a person. So instead of importing the whole dump and dropping 21 PII columns
afterward (Week 4), this reads the dump locally and writes ONLY these columns:

    L_ListingID  -> replaced by a synthetic ID (R100001, R100002, ... ordered by `id`,
                    the same numbering as week-04/pii-cleanup.sql)
    L_City, L_Keyword2 (beds), LM_Dec_3 (baths), LM_Int2_3 (sqft),
    L_SystemPrice, L_Status

The raw dump never leaves this laptop. The output CSV is gitignored (the listing data is
internship material, not ours to publish) and goes to a private S3 bucket for the seed task.

Usage: python week-12/data/extract_properties.py rets_property.sql week-12/data/properties.csv
"""
import csv
import re
import sys

KEEP = ["L_City", "L_Keyword2", "LM_Dec_3", "LM_Int2_3", "L_SystemPrice", "L_Status"]
INSERT_RE = re.compile(r"^INSERT INTO `rets_property` \((?P<cols>[^)]*)\) VALUES\s*")


def parse_values(text, start):
    """Parse one or more SQL value tuples starting at text[start]. Yields lists of values."""
    i, n = start, len(text)
    while i < n:
        while i < n and text[i] in " ,\r\n":
            i += 1
        if i >= n or text[i] == ";":
            return
        assert text[i] == "(", f"expected '(' at {i}: {text[i:i+40]!r}"
        i += 1
        row = []
        while True:
            while text[i] == " ":
                i += 1
            if text[i] == "'":  # quoted string: '' and backslash escapes
                i += 1
                buf = []
                while True:
                    c = text[i]
                    if c == "\\":
                        buf.append({"n": "\n", "r": "\r", "t": "\t", "0": ""}.get(text[i + 1], text[i + 1]))
                        i += 2
                    elif c == "'" and text[i + 1] == "'":
                        buf.append("'")
                        i += 2
                    elif c == "'":
                        i += 1
                        break
                    else:
                        buf.append(c)
                        i += 1
                row.append("".join(buf))
            else:  # NULL or a number
                j = i
                while text[j] not in ",)":
                    j += 1
                tok = text[i:j].strip()
                row.append(None if tok.upper() == "NULL" else tok)
                i = j
            if text[i] == ",":
                i += 1
                continue
            assert text[i] == ")"
            i += 1
            yield row
            break


def main(src, dst):
    rows = []
    with open(src, encoding="utf-8", errors="replace") as f:
        for line in f:
            m = INSERT_RE.match(line)
            if not m:
                continue
            cols = [c.strip(" `") for c in m.group("cols").split(",")]
            idx = {c: k for k, c in enumerate(cols)}
            for vals in parse_values(line, m.end()):
                rows.append((int(vals[idx["id"]]), [vals[idx[c]] for c in KEEP]))

    rows.sort(key=lambda r: r[0])  # same order as ROW_NUMBER() OVER (ORDER BY id)
    with open(dst, "w", newline="", encoding="utf-8") as out:
        w = csv.writer(out)
        w.writerow(["L_ListingID"] + KEEP)
        for n, (_, vals) in enumerate(rows, start=1):
            w.writerow([f"R{100000 + n}"] + ["" if v is None else v for v in vals])
    print(f"{len(rows)} rows -> {dst} (columns: L_ListingID + {', '.join(KEEP)})")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
