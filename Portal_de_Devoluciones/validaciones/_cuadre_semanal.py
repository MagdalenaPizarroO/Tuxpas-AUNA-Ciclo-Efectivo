"""Semana a semana: hoja Consolidado del Excel contra los informes del cliente."""
import pandas as pd

c = pd.read_csv("report_case_base.csv", dtype=str, keep_default_na=False)
l = pd.read_csv("report_letter_base.csv", dtype=str, keep_default_na=False)
for d in (c, l):
    d["ts"] = pd.to_datetime(d.arrival_date, format="ISO8601")
c["monto"] = pd.to_numeric(c.invoice_amount.replace("", None))

# Excel: semana, cartas_procesadas, cartas_con_error, facturas_validadas, asignadas, tipo_medico, completadas ("Casos gestionados")
excel = [
    ("2026-08-09", 171, 3, 783, 150, 571, 139), ("2026-08-16", 228, 1, 505, 121, 347, 106),
    ("2026-08-23", 565, 43, 991, 192, 726, 126), ("2026-08-30", 361, 4, 626, 203, 396, 154),
    ("2026-09-06", 727, 167, 1156, 228, 806, 214), ("2026-09-13", 544, 14, 919, 273, 644, 185),
    ("2026-09-20", 571, 10, 878, 127, 683, 103), ("2026-09-27", 568, 30, 896, 178, 643, 160),
    ("2026-10-04", 293, 43, 658, 128, 516, 113), ("2026-10-11", 604, 20, 997, 385, 557, 356),
    ("2026-10-18", 531, 7, 983, 206, 747, 200), ("2026-10-25", 564, 47, 786, 181, 548, 170),
    ("2026-11-01", 478, 13, 782, 96, 593, 86), ("2026-11-08", 579, 1, 1108, 321, 747, 264),
    ("2026-11-15", 477, 2, 799, 169, 584, 147), ("2026-11-22", 415, 4, 682, 109, 471, 80),
    ("2026-11-29", 401, 6, 662, 88, 459, 69),
]
filas = []
for ini, cp, ce, val, asig, med, gest in excel:
    a = pd.Timestamp(ini)
    b = a + pd.Timedelta(days=7)
    cc = c[(c.ts >= a) & (c.ts < b)]
    ll = l[(l.ts >= a) & (l.ts < b)]
    filas.append({
        "semana": ini,
        "cartas xl": cp, "cartas csv": len(ll), "err xl": ce, "err csv": int((ll.processing_status == "ERROR").sum()),
        "valid xl": val, "valid csv": len(cc),
        "asig xl": asig, "asig csv": int((cc.state_label != "Sin asignar").sum()),
        "med xl": med, "med csv": int((cc.reason_type == "M\u00e9dico").sum()),
        "gest xl": gest, "compl csv": int((cc.state_label == "Completada").sum()),
    })
r = pd.DataFrame(filas)
pd.set_option("display.width", 250)
print(r.to_string(index=False))
for x in ("cartas", "err", "valid", "asig", "med"):
    print(x, "diferencia semanas distintas:", int((r[x + " xl"] != r[x + " csv"]).sum()), "de", len(r),
          "| suma abs:", int((r[x + " xl"] - r[x + " csv"]).abs().sum()))
print("gest xl vs compl csv suma abs:", int((r["gest xl"] - r["compl csv"]).abs().sum()))
