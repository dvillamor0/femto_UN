# SPDX-License-Identifier: Apache-2.0
"""Resumen de resultados cocotb de un nivel: lee results/<perfil>/<nivel>/*.xml, imprime una linea por prueba y
devuelve codigo != 0 si alguna fallo.  Sin argumentos de nivel resume todos los niveles (make report)."""
import glob
import os
import sys
import xml.etree.ElementTree as ET


def level_rows(out, level):
    rows = []
    for f in sorted(glob.glob(os.path.join(out, level, "*.xml"))):
        base = os.path.basename(f)[:-4]
        try:
            root = ET.parse(f).getroot()
        except ET.ParseError:
            rows.append((base, "FAIL", "xml ilegible"))
            continue
        want = base.split("_", 1)[1] if "_" in base else base          # NN_test_nombre -> test_nombre
        cases = [tc for tc in root.iter("testcase") if tc.get("name") == want] or list(root.iter("testcase"))
        got = False
        for tc in cases:
            got = True
            bad = tc.find("failure") is not None or tc.find("error") is not None
            skip = tc.find("skipped") is not None
            msg = ""
            if bad:
                node = tc.find("failure") if tc.find("failure") is not None else tc.find("error")
                msg = (node.get("message") or node.text or "").strip().splitlines()[0][:110] if (node.get("message") or node.text) else ""
            if bad and not msg:                       # cocotb 2.0: el mensaje esta en el .log (linea AssertionError / Error)
                try:
                    lines = [l.strip() for l in open(f[:-4] + ".log", errors="replace") if "Error:" in l or "AssertionError" in l]
                    msg = lines[-1][:110] if lines else ""
                except OSError:
                    pass
            rows.append((base, "SKIP" if skip else ("FAIL" if bad else "PASS"), msg))
        if not got:
            rows.append((base, "FAIL", "sin resultados"))
    return rows


def main():
    out = sys.argv[1]
    levels = [sys.argv[2]] if len(sys.argv) > 2 else sorted(d for d in os.listdir(out) if os.path.isdir(os.path.join(out, d)))
    total_fail = 0
    lines = []
    for lv in levels:
        rows = level_rows(out, lv)
        for name, st, msg in rows:
            line = f"{st:5s} {lv:16s} {name}" + (f"   -> {msg}" if st == 'FAIL' and msg else "")
            if len(sys.argv) > 2:
                print(line)
        p = sum(r[1] == "PASS" for r in rows)
        f = sum(r[1] == "FAIL" for r in rows)
        total_fail += f
        lines.append(f"{lv:16s} total={len(rows):3d} pass={p:3d} fail={f:3d}")
        for name, st, msg in rows:
            if st == "FAIL":
                lines.append(f"    FAIL {name}: {msg}")
    if len(sys.argv) == 2:
        txt = "\n".join(lines)
        print(txt)
        open(os.path.join(out, "summary.txt"), "w").write(txt + "\n")
    sys.exit(1 if total_fail else 0)


if __name__ == "__main__":
    main()
