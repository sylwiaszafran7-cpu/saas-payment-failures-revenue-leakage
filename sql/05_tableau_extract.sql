/* =====================================================================================
   05 | TABLEAU EXTRACT
   Tableau Public cannot connect to BigQuery, so the dashboard reads one flat CSV.
   Run this query, then: Save results > CSV (local file) > dashboard/tableau_extract.csv

   Grain = one payment attempt. Invoice-level money sits on ONE row per invoice only
   (billed_usd on the first attempt, the others on the final attempt), so a plain SUM()
   in Tableau is always right and no LOD expressions are needed.
   ===================================================================================== */
SELECT
  t.transaction_id,
  t.invoice_id,
  t.customer_id,
  t.customer_segment,
  t.subscription_plan,
  t.billing_cycle,
  t.country,
  t.payment_method,
  t.payment_provider,
  t.transaction_date,
  i.invoice_month,
  t.attempt_number,
  t.status,
  t.failure_reason,
  ROUND(t.amount_usd, 2)                                                    AS amount_usd,
  i.invoice_outcome,
  i.first_retry_timing,
  IF(i.has_chargeback, 'Chargeback', i.first_failure_reason)                AS leakage_reason,
  IF(t.attempt_number = 1, 1, 0)                                            AS invoice_count,
  IF(t.attempt_number = 1 AND i.failed_first_attempt, 1, 0)                 AS failed_invoice_count,
  IF(t.attempt_number = 1 AND i.failed_first_attempt AND i.was_collected, 1, 0) AS recovered_invoice_count,
  ROUND(IF(t.attempt_number = 1, i.invoice_amount_usd, 0), 2)               AS billed_usd,
  ROUND(IF(t.attempt_number = i.attempts, i.net_leakage_usd, 0), 2)         AS net_leakage_usd,
  IF(t.attempt_number = i.attempts, r.recovery_lever, NULL)                 AS recovery_lever,
  ROUND(IF(t.attempt_number = i.attempts, COALESCE(r.max_recoverable_usd, 0), 0), 2) AS max_recoverable_usd
FROM saas_payments.vw_transactions_clean AS t
JOIN saas_payments.vw_invoices AS i
  ON i.invoice_id = t.invoice_id
LEFT JOIN saas_payments.vw_recovery_opportunity AS r
  ON r.invoice_id = t.invoice_id
ORDER BY t.transaction_id;
