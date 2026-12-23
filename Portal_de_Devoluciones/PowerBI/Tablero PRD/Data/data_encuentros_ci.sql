-----CRACION EN AWS TABLA encuentros_ci, viene del archivo de cartera interna, sirve para actualizacion de Bi 4. Devouciones


DROP TABLE IF EXISTS auna-dl-cicloefectivo.encuentros_ci;


CREATE EXTERNAL TABLE IF NOT EXISTS encuentros_ci (
    Sociedad STRING,
    Referencia STRING,
    Encuentro STRING
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.serde2.OpenCSVSerde'
WITH SERDEPROPERTIES (
    'separatorChar' = ';',
    'quoteChar' = '"',
    'escapeChar' = '\\'
)
STORED AS TEXTFILE
LOCATION 's3://luca-cruces/Listado_encuentro_CI/'
TBLPROPERTIES (
    'skip.header.line.count' = '1'
);


------ CONSULTA Y CREACION DE TABLA DE CRUCES PARA TABLA DE 'DATA_ENCUENTROS_CI'


DROP TABLE IF EXISTS auna-dl-cicloefectivo.Data_encuentros_CI;


CREATE TABLE "AwsDataCatalog"."auna-dl-cicloefectivo"."Data_encuentros_CI" AS


WITH SAP_BASE AS (
    SELECT
        TRIM(CAST(sociedad AS VARCHAR)) AS sociedad,
        TRIM(CAST(referencia AS VARCHAR)) AS referencia,
        UPPER(TRIM(CAST(sd_a_estado AS VARCHAR))) AS sd_a_estado,
        TRIM(CAST(fecha_sistema AS VARCHAR)) AS fecha_sistema,
        LPAD(
            TRIM(CAST(hora_sistema AS VARCHAR)),
            6,
            '0'
        ) AS hora_sistema
    FROM "glue-pe-auna-consolidado-bi-prd-catalog"."auna-dl-prd-sap_bw-stage-db"."zfi_hist_fact"
    WHERE
        UPPER(TRIM(CAST(sd_a_estado AS VARCHAR))) LIKE '%RECIBIDO%'
        OR UPPER(TRIM(CAST(sd_a_estado AS VARCHAR))) LIKE '%DEVUELTO%'
),


SAP_CLASIFICADO AS (
    SELECT
        *,
        CASE
            WHEN sd_a_estado LIKE '%DEVUELTO%' THEN 'DEVUELTO'
            WHEN sd_a_estado LIKE '%RECIBIDO%' THEN 'RECIBIDO'
        END AS tipo_estado
    FROM SAP_BASE
),


SAP_RANKING AS (
    SELECT
        *,
        ROW_NUMBER() OVER (
            PARTITION BY sociedad, referencia, tipo_estado
            ORDER BY fecha_sistema DESC, hora_sistema DESC
        ) AS rn
    FROM SAP_CLASIFICADO
),


SAP_FINAL AS (
    SELECT
        sociedad,
        referencia,


        MAX(
            CASE
                WHEN tipo_estado = 'RECIBIDO'
                THEN sd_a_estado
            END
        ) AS EST_RECIBIDO,


        MAX(
            CASE
                WHEN tipo_estado = 'DEVUELTO'
                THEN sd_a_estado
            END
        ) AS EST_DEVUELTO,


        MAX(
            CASE
                WHEN tipo_estado = 'RECIBIDO'
                THEN COALESCE(
                    DATE_FORMAT(
                        TRY(
                            DATE_PARSE(
                                CONCAT(fecha_sistema, hora_sistema),
                                '%Y%m%d%H%i%s'
                            )
                        ),
                        '%d/%m/%Y %H:%i:%s'
                    ),
                    DATE_FORMAT(
                        TRY(
                            DATE_PARSE(fecha_sistema, '%Y%m%d')
                        ),
                        '%d/%m/%Y'
                    )
                )
            END
        ) AS FECHA__RECIBIDO,


        MAX(
            CASE
                WHEN tipo_estado = 'DEVUELTO'
                THEN COALESCE(
                    DATE_FORMAT(
                        TRY(
                            DATE_PARSE(
                                CONCAT(fecha_sistema, hora_sistema),
                                '%Y%m%d%H%i%s'
                            )
                        ),
                        '%d/%m/%Y %H:%i:%s'
                    ),
                    DATE_FORMAT(
                        TRY(
                            DATE_PARSE(fecha_sistema, '%Y%m%d')
                        ),
                        '%d/%m/%Y'
                    )
                )
            END
        ) AS FECHA_DEVUELTO


    FROM SAP_RANKING
    WHERE rn = 1
    GROUP BY sociedad, referencia
)


SELECT
    CONCAT(
        TRIM(CAST(d.Sociedad AS VARCHAR)),
        '-',
        TRIM(CAST(d.Referencia AS VARCHAR))
    ) AS KEY_SOC_REF,


    d.Sociedad,
    d.Referencia,
    d.Encuentro,


    s.EST_RECIBIDO,
    s.EST_DEVUELTO,
    s.FECHA__RECIBIDO,
    s.FECHA_DEVUELTO


FROM "AwsDataCatalog"."auna-dl-cicloefectivo"."encuentros_ci" d


LEFT JOIN SAP_FINAL s
    ON TRIM(CAST(d.Sociedad AS VARCHAR)) = s.sociedad
    AND TRIM(CAST(d.Referencia AS VARCHAR)) = s.referencia;


------------ FIN DE CONSULTA PRINCIPAL HASTA FILA 155
    
------------ CONSULTAS DE VALIDACION


SELECT * 
FROM "auna-dl-cicloefectivo"."Data_encuentros_CI"
LIMIT 10;


revisar-
+ WHERE REFERENCIA = '01-0F770-0677565'
+ WHERE REFERENCIA = '01-0F770-0677560'


SELECT *
FROM "auna-dl-prd-sap_bw-stage-db"."zfi_hist_fact"
WHERE REFERENCIA = '01-0F135-0027465'
LIMIT 20;


------------ FIN DE CONSULTAS DE VALIDACION