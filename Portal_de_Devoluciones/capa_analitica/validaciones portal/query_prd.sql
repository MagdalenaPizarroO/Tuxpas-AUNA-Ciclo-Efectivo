SELECT
  ins."name"                               AS funder,
  s."name"                                 AS sociedad,
  i.omni_head_quarter                      AS site,
  i.invoice_number_normalized              AS invoice,
  ic.invoice_reception_date                AS invoice_recepction_date,
  i.omni_insurer_reception_date            AS omni_invoice_reception_date,
  ic.iafas_letter_date                     AS iafas_letter_date,
  rt.description                           AS reason_type,
  i.omni_encounter                         AS encounter,
  i.omni_attention_type                    AS attention_type,
  i.omni_opening_encounter_date            AS attention_date,
  i.omni_patient_name                      AS patient_name,
  i.omni_company                           AS company,
  i.omni_amount                            AS amount,
  i.omni_last_invoice_status               AS sap_status,
  i.omni_invoice_status                    AS status,
  i.omni_last_invoice_status_date          AS status_date,
  i.omni_invoice_issue_date                AS invoice_date,
  i.omni_cn_date                           AS cn_date,
  i.omni_credit_note_number                AS cn_number,
  i.omni_cn_amount                         AS cn_amount,
  i.omni_currency                          AS currency,
  (rl.created_at AT TIME ZONE 'UTC' AT TIME ZONE 'America/Lima')::date AS upload_date,
  tp.user_name                             AS upload_by_user_id,
  ic.reason_text,
  ic.observation,
  ic.is_out_of_date                        AS date_control,
  tu.user_name                             AS assign_user,
  ws."name"                                AS billing_status_name,
  CASE
    WHEN i.process_status = 'SUCCESS' THEN
      (mt.secs / 86400)::text || 'd ' ||
      LPAD(((mt.secs % 86400) / 3600)::text, 2, '0') || ':' ||
      LPAD(((mt.secs % 3600) / 60)::text, 2, '0')
    ELSE NULL
  END                                      AS management_time
FROM invoices i
LEFT JOIN invoice_cases ic        ON ic.id_invoice = i.id
LEFT JOIN reason_types rt         ON rt.id = ic.id_reason_type
LEFT JOIN return_letters rl       ON rl.id = ic.id_return_letter
LEFT JOIN sites s                 ON s.id = i.id_site
LEFT JOIN insurance_companies ins ON ins.id = i.id_insurance_company
LEFT JOIN LATERAL (
  SELECT cra_inner.assigned_user_id
  FROM case_role_assignments cra_inner
  WHERE cra_inner.id_invoice_case = ic.id
  ORDER BY cra_inner.assignment_date DESC
  LIMIT 1
) cra ON TRUE
LEFT JOIN temp_users tu       ON tu.id = cra.assigned_user_id
LEFT JOIN temp_users tp       ON tp.id = rl.upload_by_user_id
LEFT JOIN workflow_states ws  ON ws.id = ic.current_state_id
-- Tiempo de gestión: desde ic.created_at hasta el último estado final (o NOW), menos tiempo bloqueado
LEFT JOIN LATERAL (
  SELECT ch."timestamp" AS completed_at
  FROM case_history ch
  JOIN workflow_states wsf ON wsf.id = ch.to_state_id
  WHERE ch.id_invoice_case = ic.id
    AND wsf.is_final_state = true
  ORDER BY ch."timestamp" DESC
  LIMIT 1
) comp ON TRUE
LEFT JOIN LATERAL (
  SELECT COALESCE(comp.completed_at, NOW() AT TIME ZONE 'UTC') AS end_at
) mte ON TRUE
LEFT JOIN LATERAL (
  SELECT COALESCE(SUM(GREATEST(
    EXTRACT(EPOCH FROM (
      LEAST(COALESCE(cbl.end_date, mte.end_at), mte.end_at)
GREATEST(cbl.start_date, ic.created_at)
    ))::bigint, 0)), 0)::bigint AS secs
  FROM case_block_logs cbl
  WHERE cbl.id_invoice_case = ic.id
) blk ON TRUE
LEFT JOIN LATERAL (
  SELECT GREATEST(EXTRACT(EPOCH FROM (mte.end_at - ic.created_at))::bigint - blk.secs, 0) AS secs
) mt ON TRUE
WHERE (rl.created_at AT TIME ZONE 'UTC' AT TIME ZONE 'America/Lima')::date >= '2026-04-01'  -- start_date
  AND (rl.created_at AT TIME ZONE 'UTC' AT TIME ZONE 'America/Lima')::date <= '2026-04-30'  -- end_date
  AND i.id_insurance_company IN (3, 7, 12)                                                 -- funder[]
  AND i.id_site IN (1, 2, 3)                                                               -- site[]
  AND i.process_stage = 'OMNICHANNEL_VALIDATE'
  AND i.state = true
  AND ic.status = true
ORDER BY (rl.created_at AT TIME ZONE 'UTC' AT TIME ZONE 'America/Lima')::date DESC NULLS LAST;