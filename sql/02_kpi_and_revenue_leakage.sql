/* =====================================================================================
   02 | KPIs & REVENUE LEAKAGE
   Question : How much revenue do we really lose to payment failures?
   Input    : saas_payments.vw_transactions_clean, saas_payments.vw_invoices
   ===================================================================================== */


-- -------------------------------------------------------------------------------------
-- 2A. Headline KPIs (feeds the dashboard KPI cards)
-- -------------------------------------------------------------------------------------
WITH attempt_kpis AS (
  SELECT
    COUNT(*)                                            AS attempts,
    COUNTIF(is_authorised)                              AS authorised_attempts,
    SUM(IF(is_failed, amount_usd, 0))                   AS gross_failed_volume_usd
  FROM saas_payments.vw_transactions_clean
),
invoice_kpis AS (
  SELECT
    COUNT(*)                                            AS invoices,
    COUNT(DISTINCT customer_id)                         AS customers,
    SUM(invoice_amount_usd)                             AS billed_usd,
    COUNTIF(failed_first_attempt)                       AS failed_first,
    COUNTIF(failed_first_attempt AND was_collected)     AS recovered_by_retry,
    COUNTIF(was_collected)                              AS collected_invoices,
    COUNTIF(has_chargeback)                             AS chargebacks,
    SUM(IF(NOT was_collected, invoice_amount_usd, 0))   AS unrecovered_usd,
    SUM(IF(has_chargeback, invoice_amount_usd, 0))      AS chargeback_usd,
    SUM(IF(has_refund, invoice_amount_usd, 0))          AS refunded_usd,
    SUM(net_leakage_usd)                                AS net_leakage_usd
  FROM saas_payments.vw_invoices
)
SELECT
  a.attempts,
  i.invoices,
  i.customers,
  ROUND(i.billed_usd, 0)                                                     AS billed_usd,
  ROUND(100 * SAFE_DIVIDE(a.authorised_attempts, a.attempts), 1)             AS payment_success_rate_pct,
  ROUND(100 * (1 - SAFE_DIVIDE(i.failed_first, i.invoices)), 1)              AS first_attempt_success_pct,
  ROUND(100 * SAFE_DIVIDE(i.recovered_by_retry, i.failed_first), 1)          AS retry_recovery_rate_pct,
  ROUND(a.gross_failed_volume_usd, 0)                                        AS gross_failed_volume_usd,
  ROUND(i.unrecovered_usd, 0)                                                AS unrecovered_usd,
  ROUND(100 * SAFE_DIVIDE(i.chargebacks, i.collected_invoices), 2)           AS chargeback_rate_pct,
  ROUND(i.chargeback_usd, 0)                                                 AS chargeback_usd,
  ROUND(i.refunded_usd, 0)                                                   AS refunded_usd,
  ROUND(i.net_leakage_usd, 0)                                                AS net_leakage_usd,
  ROUND(100 * SAFE_DIVIDE(i.net_leakage_usd, i.billed_usd), 2)               AS net_leakage_pct_of_billed
FROM attempt_kpis AS a
CROSS JOIN invoice_kpis AS i;


-- -------------------------------------------------------------------------------------
-- 2B. Bridge: from the alarming number (gross failed volume) to the real one (net leakage)
-- -------------------------------------------------------------------------------------
WITH totals AS (
  SELECT
    (SELECT SUM(amount_usd) FROM saas_payments.vw_transactions_clean WHERE is_failed) AS gross_failed,
    SUM(IF(failed_first_attempt, invoice_amount_usd, 0))                   AS unique_failed,
    SUM(IF(failed_first_attempt AND was_collected, invoice_amount_usd, 0)) AS recovered,
    SUM(IF(has_chargeback, invoice_amount_usd, 0))                         AS chargebacks,
    SUM(net_leakage_usd)                                                   AS net_leakage
  FROM saas_payments.vw_invoices
)
SELECT 1 AS step, 'Gross failed attempt volume' AS bridge_item, ROUND(gross_failed, 0) AS usd FROM totals
UNION ALL
SELECT 2, 'Less: same invoice failing more than once', ROUND(unique_failed - gross_failed, 0) FROM totals
UNION ALL
SELECT 3, 'Less: collected by a later retry', ROUND(-recovered, 0) FROM totals
UNION ALL
SELECT 4, 'Plus: chargebacks', ROUND(chargebacks, 0) FROM totals
UNION ALL
SELECT 5, 'Net revenue leakage', ROUND(net_leakage, 0) FROM totals
ORDER BY step;


-- -------------------------------------------------------------------------------------
-- 2C. ARR impact: does an unpaid invoice make a monthly customer leave?
--     November 2026 invoices are excluded: their next billing date is after the extract.
--     Monthly billing only, because annual customers have a single invoice in the window.
-- -------------------------------------------------------------------------------------
WITH monthly_invoices AS (
  SELECT
    IF(was_collected, 'Invoice collected', 'Invoice not collected') AS invoice_result,
    customer_billed_again,
    customer_arr_usd
  FROM saas_payments.vw_invoices
  WHERE billing_cycle = 'Monthly'
    AND invoice_month < DATE '2026-11-01'
)
SELECT
  invoice_result,
  COUNT(*)                                                              AS invoices,
  COUNTIF(NOT customer_billed_again)                                    AS customers_lost,
  ROUND(100 * SAFE_DIVIDE(COUNTIF(NOT customer_billed_again), COUNT(*)), 1) AS next_month_churn_pct,
  ROUND(SUM(IF(NOT customer_billed_again, customer_arr_usd, 0)), 0)     AS arr_lost_usd
FROM monthly_invoices
GROUP BY invoice_result
ORDER BY invoice_result;


-- -------------------------------------------------------------------------------------
-- 2D. Closing ARR, to put the dollar amounts above in proportion
--     Monthly: customers billed and collected in the last month x 12
--     Annual : contracts billed and collected in the 12-month window
-- -------------------------------------------------------------------------------------
SELECT
  billing_cycle,
  COUNT(DISTINCT customer_id)                                           AS active_customers,
  ROUND(SUM(customer_arr_usd), 0)                                       AS closing_arr_usd,
  ROUND(100 * SAFE_DIVIDE(SUM(customer_arr_usd), SUM(SUM(customer_arr_usd)) OVER ()), 1) AS share_pct
FROM saas_payments.vw_invoices
WHERE was_collected
  AND (billing_cycle = 'Annual' OR invoice_month = DATE '2026-11-01')
GROUP BY billing_cycle
ORDER BY billing_cycle;
