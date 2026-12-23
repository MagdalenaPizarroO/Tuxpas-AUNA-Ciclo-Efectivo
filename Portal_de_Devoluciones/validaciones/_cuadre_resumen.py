"""Cuadre del Resumen del Excel consolidado contra report_case_base y report_letter_base (solo informes del cliente)."""
import pandas as pd

c = pd.read_csv("report_case_base.csv", dtype=str, keep_default_na=False)
l = pd.read_csv("report_letter_base.csv", dtype=str, keep_default_na=False)
c["fecha"] = pd.to_datetime(c.arrival_date, format="ISO8601").sub(pd.Timedelta(hours=5)).dt.normalize()
l["fecha"] = pd.to_datetime(l.arrival_date, format="ISO8601").sub(pd.Timedelta(hours=5)).dt.normalize()
c["monto"] = pd.to_numeric(c.invoice_amount.replace("", None))

# Ventanas del Excel (semanas dom-sab, asignadas al mes de su dia de inicio) y meses calendario
ventanas = {
    "Agosto": ("2026-08-09", "2026-08-29"), "Setiembre": ("2026-08-30", "2026-10-03"),
    "Octubre": ("2026-10-04", "2026-10-31"), "Noviembre": ("2026-11-01", "2026-12-05"),
}
calendario = {
    "Agosto": ("2026-08-01", "2026-08-31"), "Setiembre": ("2026-09-01", "2026-09-30"),
    "Octubre": ("2026-10-01", "2026-10-31"), "Noviembre": ("2026-11-01", "2026-11-30"),
}


def rango(df, a, b):
    return df[(df.fecha >= a) & (df.fecha <= b)]


def casos(d):
    asig = d[d.state_label != "Sin asignar"]
    comp = d[d.state_label == "Completada"]
    gest = d[d.state_label.isin(["Completada", "En curso"])]
    adm = d[d.reason_type == "Administrativo"]
    med = d[d.reason_type == "M\u00e9dico"]
    return {
        "validadas": len(d), "validadas_fact_distintas": d.invoice_id.nunique(),
        "monto_validado": round(d.monto.sum()),
        "tipo_admin": len(adm), "tipo_medico": len(med),
        "asignadas": len(asig), "monto_asignadas": round(asig.monto.sum()),
        "completadas": len(comp), "completadas_fact_distintas": comp.invoice_id.nunique(),
        "completadas+en_curso": len(gest), "monto_completadas": round(comp.monto.sum()),
        "reingresos": (d.observation == "Reingreso").sum(), "duplicados": (d.observation == "Duplicado").sum(),
        "fuera_de_fecha": (d.date_control == "Fuera de fecha").sum(),
        "admin_asignadas": len(adm[adm.state_label != "Sin asignar"]),
        "medico_asignadas": len(med[med.state_label != "Sin asignar"]),
        "admin_completadas": len(adm[adm.state_label == "Completada"]),
        "medico_completadas": len(med[med.state_label == "Completada"]),
    }


def cartas(d):
    return {
        "recibidas": len(d), "con_error": (d.processing_status == "ERROR").sum(),
        "procesadas(SUCCESS)": (d.processing_status == "SUCCESS").sum(),
        "activas": (d.is_active == "t").sum(),
        "con_error_activas": ((d.processing_status == "ERROR") & (d.is_active == "t")).sum(),
        "success_activas": ((d.processing_status == "SUCCESS") & (d.is_active == "t")).sum(),
    }


pd.set_option("display.width", 250)
for nombre, ref in [("VENTANAS DEL EXCEL (semanas)", ventanas), ("MESES CALENDARIO", calendario)]:
    print("=" * 20, nombre)
    print(pd.DataFrame({m: casos(rango(c, *r)) for m, r in ref.items()}).to_string())
    print(pd.DataFrame({m: cartas(rango(l, *r)) for m, r in ref.items()}).to_string())

