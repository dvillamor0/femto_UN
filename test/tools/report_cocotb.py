# SPDX-License-Identifier: Apache-2.0
"""Resultados de cocotb con el formato (y los colores) de la tabla "regression" de cocotb.

  report_cocotb.py <dir_resultados> <nivel>   tabla de un nivel (la llama run_cocotb_level.sh)
  report_cocotb.py <dir_resultados>           resumen de todos los niveles (make report / make all)

Lee results/<perfil>/<nivel>/NN_<prueba>.xml (cada prueba corre en su propia simulacion y guarda su .fst).
Devuelve codigo != 0 si alguna prueba fallo.  Colores: ANSI cuando stdout es una terminal (COCOTB_ANSI_OUTPUT=1/0 lo fuerza,
NO_COLOR lo desactiva), igual que cocotb.
"""
import glob
import os
import sys
import xml.etree.ElementTree as ET

if os.environ.get("NO_COLOR") or os.environ.get("COCOTB_ANSI_OUTPUT") == "0":
    COLOR = False
elif os.environ.get("COCOTB_ANSI_OUTPUT") == "1" or os.environ.get("FORCE_COLOR"):
    COLOR = True
else:
    COLOR = sys.stdout.isatty()

RED, GREEN, YELLOW, CYAN, BOLD, DIM, RESET = "\033[31m", "\033[32m", "\033[33m", "\033[36m", "\033[1m", "\033[2m", "\033[0m"


def paint(txt, *codes):
    return ("".join(codes) + txt + RESET) if COLOR and codes else txt


STATUS_COLOR = {"PASS": GREEN, "FAIL": RED, "SKIP": YELLOW}


def level_rows(out, level):
    """[(nombre, estado, sim_ns, real_s, mensaje, ruta_fst)] de un nivel."""
    rows = []
    for f in sorted(glob.glob(os.path.join(out, level, "*.xml"))):
        base = os.path.basename(f)[:-4]                                   # NN_test_nombre
        want = base.split("_", 1)[1] if "_" in base else base
        try:
            root = ET.parse(f).getroot()
        except ET.ParseError:
            rows.append((want, "FAIL", 0.0, 0.0, "xml ilegible", None))
            continue
        tcs = [tc for tc in root.iter("testcase") if tc.get("name") == want] or list(root.iter("testcase"))
        if not tcs:
            rows.append((want, "FAIL", 0.0, 0.0, "sin resultados (la simulacion no termino)", None))
        for tc in tcs:
            node = tc.find("failure") if tc.find("failure") is not None else tc.find("error")
            bad = node is not None
            skip = tc.find("skipped") is not None
            msg = ""
            if bad:
                msg = ((node.get("message") or node.text or "").strip().splitlines() or [""])[0]
                if not msg:                                               # cocotb 2.0: el detalle esta en el .log
                    try:
                        lines = [l.strip() for l in open(f[:-4] + ".log", errors="replace") if "Error:" in l or "AssertionError" in l]
                        msg = lines[-1] if lines else ""
                    except OSError:
                        pass
            fst = f[:-4] + ".fst"
            rows.append((f"{tc.get('classname', '')}.{tc.get('name')}", "SKIP" if skip else ("FAIL" if bad else "PASS"),
                         float(tc.get("sim_time_ns") or 0), float(tc.get("time") or 0), msg, fst if os.path.exists(fst) else None))
    return rows


def ratio(sim, real):
    return sim / real if real > 0 else 0.0


def table(rows, title=None):
    """Tabla identica a la 'regression summary' de cocotb 2.0."""
    w = max([len(r[0]) for r in rows] + [len("TEST")]) + 1
    width = w + 2 + 6 + 2 + 13 + 2 + 13 + 2 + 12 + 4
    bar = "*" * width
    out = []
    if title:
        out.append(paint(f"  {title}", BOLD, CYAN))
    out.append(paint(bar, DIM))
    out.append(paint("** " + f"{'TEST':<{w}}  {'STATUS':>6}  {'SIM TIME (ns)':>13}  {'REAL TIME (s)':>13}  {'RATIO (ns/s)':>12} **", BOLD))
    out.append(paint(bar, DIM))
    for name, st, sim, real, msg, fst in rows:
        col = STATUS_COLOR[st]
        stat = paint(f"{st:>6}", BOLD, col)
        out.append(paint("** ", DIM) + paint(f"{name:<{w}}", col if st == "FAIL" else "") + f"  {stat}  {sim:>13.2f}  {real:>13.2f}  {ratio(sim, real):>12.2f}" + paint(" **", DIM))
    out.append(paint(bar, DIM))
    p, f, s = (sum(r[1] == k for r in rows) for k in ("PASS", "FAIL", "SKIP"))
    sim, real = sum(r[2] for r in rows), sum(r[3] for r in rows)
    summ = f"TESTS={len(rows)} PASS={paint(str(p), GREEN) if p else p} FAIL={paint(str(f), BOLD, RED) if f else f} SKIP={s}"
    plain = f"TESTS={len(rows)} PASS={p} FAIL={f} SKIP={s}"
    pad = " " * max(1, w + 2 + 6 + 2 - len(plain))
    out.append(paint("** ", DIM) + summ + pad + f"{sim:>13.2f}  {real:>13.2f}  {ratio(sim, real):>12.2f}" + paint(" **", DIM))
    out.append(paint(bar, DIM))
    for name, st, sim, real, msg, fst in rows:
        if st == "FAIL":
            out.append(paint(f"  \u2717 {name}", BOLD, RED))
            if msg:
                out.append(paint(f"      {msg[:180]}", RED))
    return "\n".join(out)


def main():
    out = sys.argv[1]
    total_fail = 0
    if len(sys.argv) > 2:                                                  # un nivel
        rows = level_rows(out, sys.argv[2])
        print(table(rows, title=sys.argv[2]))
        sys.exit(1 if any(r[1] == "FAIL" for r in rows) else 0)
    levels = sorted(d for d in os.listdir(out) if os.path.isdir(os.path.join(out, d)))
    lines, plain = [], []
    tp = tf = 0
    w = max([len(l) for l in levels] + [5]) + 1
    lines.append(paint(f"  {'NIVEL':<{w}} {'PRUEBAS':>8} {'PASS':>6} {'FAIL':>6}", BOLD))
    plain.append(f"{'nivel':<{w}} total pass fail")
    for lv in levels:
        rows = level_rows(out, lv)
        p, f = sum(r[1] == "PASS" for r in rows), sum(r[1] == "FAIL" for r in rows)
        tp += p
        tf += f
        lines.append(f"  {lv:<{w}} {len(rows):>8} {paint(str(p), GREEN):>{6 + (len(paint('0', GREEN)) - 1 if COLOR else 0)}} "
                     f"{paint(str(f), BOLD, RED) if f else str(f):>{6 + (len(paint('0', BOLD, RED)) - 1 if COLOR and f else 0)}}")
        plain.append(f"{lv:<{w}} {len(rows)} {p} {f}")
        for r in rows:
            if r[1] == "FAIL":
                lines.append(paint(f"      \u2717 {r[0]}: {r[4][:150]}", RED))
                plain.append(f"    FAIL {r[0]}: {r[4]}")
    lines.append(paint(f"  TOTAL: {tp + tf} pruebas   {tp} PASS   {tf} FAIL", BOLD, RED if tf else GREEN))
    print("\n".join(lines))
    open(os.path.join(out, "summary.txt"), "w").write("\n".join(plain) + "\n")
    sys.exit(1 if tf else 0)


if __name__ == "__main__":
    main()
