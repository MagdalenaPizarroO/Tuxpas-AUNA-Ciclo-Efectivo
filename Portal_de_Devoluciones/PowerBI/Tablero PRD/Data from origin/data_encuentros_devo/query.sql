----------------------------CREACIONDE TABLA EN DATA CATALOG
DROP TABLE IF EXISTS auna-dl-cicloefectivo.listado_encuentros_devo;


CREATE EXTERNAL TABLE listado_encuentros_devo (
    encuentros STRING,
    Nro_Factura STRING
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES (
    'separatorChar' = ';',
    'quoteChar' = '"',
    'escapeChar' = '\\'
)
STORED AS TEXTFILE
LOCATION 's3://luca-cruces/Listado_encuentros_devo/'
TBLPROPERTIES (
    'skip.header.line.count' = '1'
);


    
-----------------------------CREACION DE TABLA EJECUTAR


DROP TABLE IF EXISTS auna-dl-cicloefectivo.Data_encuentros_devo;


CREATE TABLE "AwsDataCatalog"."auna-dl-cicloefectivo"."Data_encuentros_devo" AS


WITH bwt AS (
    SELECT
        b.epis_pk,
        MIN(b.epis_apertura_fech) AS fecha_apertura,
        MAX(b.fecha_alta_medica) AS fecha_alta,
        MAX(tipo.tipo_episodio_desc) AS tipo_episodio_desc,
        MAX(mecan.mecan_fact_desc) AS mecan_fact_desc


    FROM "glue-pe-auna-consolidado-bi-prd-catalog"."auna-dl-prd-analytics-cubofoundation"."bwt_fact_completo" b


    LEFT JOIN "auna_dl_staging_his510"."xhisprd_tipo_episodio" tipo
        ON tipo.tipo_episodio_pk = b.tipo_episodio_pk


    LEFT JOIN "auna_dl_staging_his510"."xhisprd_mecanismo_fact" mecan
        ON mecan.mecan_fact_pk = b.mecan_fact_pk


    GROUP BY
        b.epis_pk
),


/* ============================================================
   ÚLTIMO ESTADO SAP POR REFERENCIA
   ============================================================ */


zfi_ultimo AS (
    SELECT
        referencia,
        sd_a_estado,
        fecha_sistema,
        hora_sistema,
        fecha_hora_sistema


    FROM (
        SELECT
            referencia,
            sd_a_estado,
            fecha_sistema,
            hora_sistema,


            TRY(
                DATE_PARSE(
                    CONCAT(
                        CAST(fecha_sistema AS VARCHAR),
                        LPAD(CAST(hora_sistema AS VARCHAR), 6, '0')
                    ),
                    '%Y%m%d%H%i%s'
                )
            ) AS fecha_hora_sistema,


            ROW_NUMBER() OVER (
                PARTITION BY referencia
                ORDER BY
                    TRY(
                        DATE_PARSE(
                            CONCAT(
                                CAST(fecha_sistema AS VARCHAR),
                                LPAD(CAST(hora_sistema AS VARCHAR), 6, '0')
                            ),
                            '%Y%m%d%H%i%s'
                        )
                    ) DESC
            ) AS rn


        FROM "auna-dl-prd-sap_bw-stage-db"."zfi_hist_fact"
    )


    WHERE rn = 1
),


/* ============================================================
   IMPORTE NETO DIRECTAMENTE DESDE 0BILL_NUM
   ============================================================ */


factura_abono AS (
    SELECT
        bill.ref_doc_no,
        MAX(bill.netvalinv) AS netvalinv


    FROM "auna-dl-prd-sap_bw-stage-db"."0bill_num" bill


    GROUP BY
        bill.ref_doc_no
)


/* ============================================================
   RESULTADO FINAL
   ============================================================ */


SELECT
    d.ENCUENTROS AS ENCUENTRO,
    d.Nro_Factura,


    /* LLAVE: FACTURA - ENCUENTRO */
    CONCAT(
        CAST(d.Nro_Factura AS VARCHAR),
        '-',
        CAST(d.ENCUENTROS AS VARCHAR)
    ) AS Key_Factura_Encuentro,


    b.fecha_apertura,
    b.fecha_alta,
    b.tipo_episodio_desc,
    b.mecan_fact_desc,


    z.sd_a_estado AS Estado_SAP,
    z.fecha_hora_sistema,


    /* IMPORTE NETO DESDE 0BILL_NUM */
    f.netvalinv AS Importe_Neto_Factura


FROM "awsdatacatalog"."auna-dl-cicloefectivo"."listado_encuentros_devo" d


LEFT JOIN bwt b
    ON CAST(d.ENCUENTROS AS VARCHAR)
     = CAST(b.epis_pk AS VARCHAR)


LEFT JOIN zfi_ultimo z
    ON TRIM(CAST(d.Nro_Factura AS VARCHAR))
     = TRIM(CAST(z.referencia AS VARCHAR))


LEFT JOIN factura_abono f
    ON TRIM(CAST(d.Nro_Factura AS VARCHAR))
     = TRIM(CAST(f.ref_doc_no AS VARCHAR));


----- fin de consulta de creacion de tabla LINEA 149