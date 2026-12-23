"""Tablas de hechos de la capa analítica. Cada función equivale a un archivo de capa_analitica/fact/.

Las reglas de negocio están documentadas en el encabezado de cada .sql de capa_analitica/fact/;
aquí se repiten solo las que tienen una traducción no evidente a PySpark.
"""

from __future__ import annotations

from datetime import date
from typing import Dict

from pyspark.sql import Column, DataFrame, Window
from pyspark.sql import functions as F

from .dimensiones import SIN_DATO, VACIO_SAP, segmento, valor_o


def _es_asignacion(codigo: Column) -> Column:
    """Paso a un estado ...PENDING (sin contar PENDING_ASSIGNMENT)."""
    return codigo.endswith("PENDING") & ~codigo.endswith("PENDING_ASSIGNMENT")


def _dias_entre(desde: str, hasta: str) -> Column:
    """date_diff('second', desde, hasta) / 86400.0, con los segundos truncados como en Athena."""
    return F.expr(f"(unix_millis({hasta}) - unix_millis({desde})) div 1000") / F.lit(86400.0)


def _rango_importe(monto: Column) -> Column:
    """Rangos del negocio (0.15) sobre omni_amount. El límite superior es inclusivo."""
    return (
        F.when(monto.isNull(), "(sin monto)")
        .when(monto <= 250, "a. hasta 250")
        .when(monto <= 500, "b. 250 a 500")
        .when(monto <= 1000, "c. 500 a 1,000")
        .when(monto <= 5000, "d. 1,000 a 5,000")
        .when(monto <= 10000, "e. 5,000 a 10,000")
        .when(monto <= 20000, "f. 10,000 a 20,000")
        .when(monto <= 30000, "g. 20,000 a 30,000")
        .when(monto <= 50000, "h. 30,000 a 50,000")
        .otherwise("i. más de 50,000")
    )


def fact_caso_devolucion(stg: Dict[str, DataFrame], fecha_corte: date) -> DataFrame:
    estados = stg["workflow_states"]
    eventos = (
        stg["case_history"].join(estados.select(F.col("id_estado").alias("to_state_id"), "code", "es_final"), "to_state_id", "inner")
        .groupBy("id_caso")
        .agg(
            F.min(F.when(_es_asignacion(F.col("code")), F.col("ts_evento"))).alias("ts_asignado"),
            F.min(F.when(F.col("code").endswith("IN_PROGRESS"), F.col("ts_evento"))).alias("ts_inicio"),
            F.max(F.when(F.col("es_final"), F.col("ts_evento"))).alias("ts_completado"),
            F.sum(F.when(_es_asignacion(F.col("code")), 1).otherwise(0)).alias("n_asignaciones"),
        )
    )
    facturas = stg["invoices"].select(
        "id_invoice", "invoice_number_normalized", "omni_encounter", "id_insurance_company", "id_site",
        "monto", "fecha_apertura", "fecha_cierre",
        valor_o(F.col("omni_head_quarter_id"), SIN_DATO).alias("id_sede_omni"),
        valor_o(F.col("omni_attention_type"), SIN_DATO).alias("tipo_atencion"),
        valor_o(F.col("omni_last_invoice_status"), VACIO_SAP).alias("estado_sap"),
        F.coalesce(F.col("omni_invoice_status") != "NO EXISTE", F.lit(False)).alias("tiene_datos_omni_f"),
    )
    cartas = stg["return_letters"].select(
        F.col("id_carta").alias("id_return_letter"),
        valor_o(F.col("source"), SIN_DATO).alias("codigo_canal_c"),
        F.col("ts_carta").alias("ts_devolucion"),
    )
    estado_actual = estados.select(F.col("id_estado").alias("current_state_id"), F.col("code").alias("code_estado"))

    base = (
        stg["invoice_cases"]
        .join(facturas, "id_invoice", "left")
        .join(cartas, "id_return_letter", "left")
        .join(eventos, "id_caso", "left")
        .join(estado_actual, "current_state_id", "left")
        .withColumn("fecha_corte", F.lit(fecha_corte))
        .withColumn("tipo_atencion", F.coalesce(F.col("tipo_atencion"), F.lit(SIN_DATO)))
        .withColumn("estado_sap", F.coalesce(F.col("estado_sap"), F.lit(VACIO_SAP)))
        .withColumn("id_sede_omni", F.coalesce(F.col("id_sede_omni"), F.lit(SIN_DATO)))
        .withColumn("codigo_canal", F.coalesce(F.col("codigo_canal_c"), F.lit(SIN_DATO)))
        .withColumn("tiene_datos_omni", F.coalesce(F.col("tiene_datos_omni_f"), F.lit(False)))
        .withColumn("n_asignaciones", F.coalesce(F.col("n_asignaciones"), F.lit(0)).cast("long"))
        .withColumn("fecha_devolucion", F.col("ts_devolucion").cast("date"))
        .withColumn(
            "fecha_ref_apertura",
            F.when(F.col("tipo_atencion") == "HOSP", F.coalesce(F.col("fecha_cierre"), F.col("fecha_apertura")))
            .otherwise(F.col("fecha_apertura")),
        )
    )
    fuera = F.coalesce(F.col("fuera_de_fecha"), F.lit(False))
    codigo = F.col("code_estado")
    return base.select(
        "id_caso",
        "id_invoice",
        "id_return_letter",
        "id_reason_type",
        "current_state_id",
        F.col("assigned_user_id").alias("id_usuario_asignado"),
        "id_insurance_company",
        "id_site",
        "id_sede_omni",
        "codigo_canal",
        valor_o(F.col("observation"), SIN_DATO).alias("codigo_observacion"),
        F.coalesce(F.col("observation") == "REENTRY", F.lit(False)).alias("es_reingreso"),
        F.coalesce(F.col("observation") == "DUPLICATED", F.lit(False)).alias("es_duplicado"),
        "tipo_atencion",
        "estado_sap",
        "es_activo",
        "motivo_baja",
        "fecha_baja",
        fuera.alias("fuera_de_fecha"),
        "ts_caso",
        F.col("ts_caso").cast("date").alias("fecha_caso"),
        "ts_devolucion",
        "fecha_devolucion",
        "fecha_asignacion",
        # Asignada = alguna vez salio de "pendiente de asignar". assignment_date no se borra si el caso vuelve a ese estado
        # (case_history no registra esa vuelta), por eso es la fuente y no ts_asignado.
        F.col("fecha_asignacion").isNotNull().alias("es_asignado"),
        "fecha_recepcion_factura",
        "origen_fecha_recepcion",
        "fecha_carta",
        "fecha_apertura",
        "fecha_cierre",
        "fecha_ref_apertura",
        "ts_asignado",
        "ts_inicio",
        "ts_completado",
        "n_asignaciones",
        (F.col("n_asignaciones") > 1).alias("es_reasignado"),
        "fecha_corte",
        F.when(F.col("ts_completado").isNotNull(), _dias_entre("ts_devolucion", "ts_completado")).alias("dias_gestion"),
        F.datediff(F.col("fecha_corte"), F.col("fecha_devolucion")).alias("dias_desde_carta"),
        F.datediff(F.col("fecha_corte"), F.col("fecha_ref_apertura")).alias("dias_desde_apertura"),
        F.when(F.col("fecha_devolucion").isNull(), "(sin fecha)")
        .when(F.datediff(F.col("fecha_corte"), F.col("fecha_devolucion")) <= 30, "<= 30 días")
        .otherwise("> 30 días").alias("rango_antiguedad_carta"),
        F.when(F.col("fecha_ref_apertura").isNull(), "(sin fecha)")
        .when(F.datediff(F.col("fecha_corte"), F.col("fecha_ref_apertura")) <= 180, "<= 180 días")
        .otherwise("> 180 días").alias("rango_antiguedad_apertura"),
        _rango_importe(F.col("monto")).alias("rango_importe"),
        "invoice_number_normalized",
        "omni_encounter",
        "monto",
        F.col("monto").isNull().alias("sin_monto"),
        "tiene_datos_omni",
        F.coalesce(codigo.endswith("COMPLETED"), F.lit(False)).alias("es_completado"),
        F.coalesce(codigo.endswith("COMPLETED") | codigo.endswith("IN_PROGRESS"), F.lit(False)).alias("es_gestionado"),
        (~fuera).alias("es_base_adherencia"),
    )


def fact_caso_evento(stg: Dict[str, DataFrame]) -> DataFrame:
    estados = stg["workflow_states"]
    eventos = stg["case_history"].join(
        estados.select(F.col("id_estado").alias("to_state_id"), F.col("code").alias("code_destino")), "to_state_id", "left"
    ).withColumn("es_asignacion", F.coalesce(_es_asignacion(F.col("code_destino")), F.lit(False)))

    orden = Window.partitionBy("id_caso", "es_asignacion").orderBy(F.col("ts_evento").asc_nulls_last(), F.col("id_evento").asc())
    por_caso = Window.partitionBy("id_caso")
    numerados = eventos.withColumn(
        "numero_asignacion", F.when(F.col("es_asignacion"), F.row_number().over(orden))
    ).withColumn(
        "n_asignaciones_caso", F.sum(F.when(F.col("es_asignacion"), 1).otherwise(0)).over(por_caso).cast("long")
    )

    usuarios = stg["temp_users"].where(F.col("id_usuario") != "0").select("id_usuario", "user_name_norm")
    casos = stg["invoice_cases"].select("id_caso", "id_invoice", "id_return_letter", "current_state_id", "es_activo")
    estado_caso = estados.select(F.col("id_estado").alias("current_state_id"), F.col("code").alias("code_caso"))
    facturas = stg["invoices"].select("id_invoice", "monto")
    cartas = stg["return_letters"].select(F.col("id_carta").alias("id_return_letter"), "ts_carta")

    unido = (
        numerados.join(usuarios, "user_name_norm", "left")
        .join(casos, "id_caso", "left")
        .join(estado_caso, "current_state_id", "left")
        .join(facturas, "id_invoice", "left")
        .join(cartas, "id_return_letter", "left")
    )
    numero = F.col("numero_asignacion")
    return unido.select(
        "id_evento",
        "id_caso",
        "id_workflow_rule",
        "from_state_id",
        "to_state_id",
        "user_name_norm",
        "id_usuario",
        F.col("id_usuario").isNull().alias("usuario_sin_match"),
        F.coalesce(F.col("es_activo"), F.lit(False)).alias("es_activo_caso"),
        "es_asignacion",
        numero.cast("long").alias("numero_asignacion"),
        "n_asignaciones_caso",
        F.coalesce(numero > 1, F.lit(False)).alias("es_reasignacion"),
        F.coalesce(numero == F.col("n_asignaciones_caso"), F.lit(False)).alias("es_asignacion_vigente"),
        "id_invoice",
        "current_state_id",
        segmento(F.col("code_caso")).alias("segmento_caso"),
        "monto",
        "ts_evento",
        F.col("ts_evento").cast("date").alias("fecha_evento"),
        F.col("ts_carta").cast("date").alias("fecha_devolucion"),
    )


def fact_carta(stg: Dict[str, DataFrame]) -> DataFrame:
    casos_por_carta = stg["invoice_cases"].groupBy(F.col("id_return_letter").alias("id_carta")).agg(
        F.count(F.lit(1)).alias("n_casos"),
        F.sum(F.when(F.col("es_activo"), 1).otherwise(0)).alias("n_casos_activos"),
    )
    aseguradora_por_blueprint = (
        stg["insurance_blueprints"]
        .select(F.col("blueprint_id").alias("id_insurance_blueprint"), F.col("insurance_company_code").cast("int").alias("codigo"))
        .join(
            stg["insurance_companies"].select(
                F.col("id_insurance_company").alias("id_aseguradora_bp"), F.col("code").cast("int").alias("codigo")
            ),
            "codigo",
            "inner",
        )
        .select("id_insurance_blueprint", "id_aseguradora_bp")
    )
    rl = stg["return_letters"]
    unido = rl.join(casos_por_carta, "id_carta", "left").join(aseguradora_por_blueprint, "id_insurance_blueprint", "left")
    n_casos = F.coalesce(F.col("n_casos"), F.lit(0)).cast("long")
    return unido.select(
        "id_carta",
        valor_o(F.col("source"), SIN_DATO).alias("codigo_canal"),
        "es_activa",
        "process_stage",
        "process_status",
        "process_error",
        F.coalesce(F.col("process_status") == "ERROR", F.lit(False)).alias("es_error"),
        F.coalesce((F.col("process_status") == "ERROR") & F.col("es_activa"), F.lit(False)).alias("es_error_vigente"),
        F.coalesce(F.col("process_status") == "SUCCESS", F.lit(False)).alias("es_exitosa"),
        F.when(F.col("process_status") == "ERROR", F.coalesce(F.col("process_error"), F.lit("(sin tipo de error)"))).alias("tipo_error"),
        n_casos.alias("n_casos"),
        F.coalesce(F.col("n_casos_activos"), F.lit(0)).cast("long").alias("n_casos_activos"),
        (n_casos > 0).alias("tiene_casos"),
        F.coalesce(F.col("id_aseguradora_bp"), F.col("id_insurance_company")).alias("id_insurance_company"),
        F.when(F.col("id_aseguradora_bp").isNotNull(), "BLUEPRINT")
        .when(F.col("id_insurance_company").isNotNull(), "CARGA")
        .otherwise("SIN DATO").alias("origen_aseguradora"),
        "letter_number",
        "ts_carta",
        F.col("ts_carta").cast("date").alias("fecha_devolucion"),
    )


def fact_factura_draft(stg: Dict[str, DataFrame]) -> DataFrame:
    claves = stg["invoice_drafts"].groupBy(F.col("id_return_letter").alias("id_carta"), "invoice_number").agg(
        F.count(F.lit(1)).alias("n_drafts"),
        F.sum(F.when(F.col("process_status") == "ERROR", 1).otherwise(0)).alias("n_error"),
        F.sum(F.when(F.col("process_status") == "SUCCESS", 1).otherwise(0)).alias("n_ok"),
        F.min("ts_draft").alias("ts_primer_draft"),
        F.max("id_site").alias("id_site_draft"),
        F.max("id_insurance_company").alias("id_insurance_company"),
        F.max("id_reason_type").alias("id_reason_type"),
    )
    por_numero = stg["invoices"].groupBy("invoice_number").agg(
        F.max("monto").alias("monto"),
        F.max(F.when(F.col("id_site") == "", None).otherwise(F.col("id_site"))).alias("id_site_invoice"),
    ).withColumn("existe", F.lit(True))
    cartas = stg["return_letters"].select("id_carta", "ts_carta", F.col("es_activa").alias("es_carta_activa"))

    detalle = (
        claves.join(por_numero, "invoice_number", "left")
        .join(cartas, "id_carta", "left")
        .withColumn("solo_error", (F.col("n_error") > 0) & (F.col("n_ok") == 0))
        .withColumn("existe_en_invoices", F.coalesce(F.col("existe"), F.lit(False)))
        .withColumn("es_carta_activa", F.coalesce(F.col("es_carta_activa"), F.lit(False)))
    )
    orden = Window.partitionBy("invoice_number", "solo_error").orderBy(F.col("ts_primer_draft").asc_nulls_last(), F.col("id_carta").asc())
    return detalle.select(
        F.concat(F.col("id_carta"), F.lit("|"), F.coalesce(F.col("invoice_number"), F.lit(""))).alias("clave_draft"),
        "id_carta",
        "invoice_number",
        F.col("invoice_number").isNull().alias("sin_numero_factura"),
        F.col("n_drafts").cast("long").alias("n_drafts"),
        F.col("n_error").cast("long").alias("n_error"),
        F.col("n_ok").cast("long").alias("n_ok"),
        "solo_error",
        "es_carta_activa",
        # Error vigente: sigue sin resolver. Excluye las que ya existen en invoices (se recuperaron en un reproceso y tienen
        # caso) y las de cartas que un usuario desactivo.
        (F.col("solo_error") & ~F.col("existe_en_invoices") & F.col("es_carta_activa")).alias("es_error_vigente"),
        "existe_en_invoices",
        "monto",
        F.col("monto").isNotNull().alias("tiene_importe"),
        F.when(F.col("invoice_number").isNull(), F.lit(False))
        .otherwise(F.row_number().over(orden) == 1).alias("es_primera_aparicion_numero"),
        F.coalesce(F.col("id_site_draft"), F.col("id_site_invoice")).alias("id_site"),
        "id_insurance_company",
        "id_reason_type",
        "ts_primer_draft",
        F.col("ts_carta").cast("date").alias("fecha_devolucion"),
    )


def construir(stg: Dict[str, DataFrame], fecha_corte: date) -> Dict[str, DataFrame]:
    return {
        "fact_caso_devolucion": fact_caso_devolucion(stg, fecha_corte),
        "fact_caso_evento": fact_caso_evento(stg),
        "fact_carta": fact_carta(stg),
        "fact_factura_draft": fact_factura_draft(stg),
    }
