/* =====================================================================================
   03 | ROOT CAUSE & SEGMENT ANALYSIS
   Question : Where does the leakage come from, and is it structural or a one-off?
   Input    : saas_payments.vw_invoices
   Note     : "failure rate" below = share of INVOICES whose first attempt failed
   ===================================================================================== */


-- -------------------------------------------------------------------------------------
-- 3A. Country x payment method (dashboard heatmap). Cells under 50 invoices are hidden
--     because one or two failures would swing the rate.
-- -------------------------------------------------------------------------------------
WITH cells AS (
  SELECT
    country,
    payment_method,
    COUNT(*)                      AS invoices,
    COUNTIF(failed_first_attempt) AS failed_invoices,
    SUM(invoice_amount_usd)       AS billed_usd,
    SUM(net_leakage_usd)          AS net_leakage_usd
  FROM saas_payments.vw_invoices
  GROUP BY country, payment_method
)
SELECT
  RANK() OVER (ORDER BY net_leakage_usd DESC)                              AS leakage_rank,
  country,
  payment_method,
  invoices,
  ROUND(100 * SAFE_DIVIDE(failed_invoices, invoices), 1)                   AS failure_rate_pct,
  ROUND(net_leakage_usd, 0)                                                AS net_leakage_usd,
  ROUND(100 * SAFE_DIVIDE(net_leakage_usd, SUM(net_leakage_usd) OVER ()), 1) AS share_of_leakage_pct,
  ROUND(100 * SAFE_DIVIDE(billed_usd, SUM(billed_usd) OVER ()), 1)         AS share_of_billing_pct
FROM cells
WHERE TRUE
QUALIFY invoices >= 50
ORDER BY leakage_rank;


-- -------------------------------------------------------------------------------------
-- 3B. Pareto by root cause (reason of the FIRST failed attempt; chargebacks on their own)
-- -------------------------------------------------------------------------------------
WITH reasons AS (
  SELECT
    IF(has_chargeback, 'Chargeback', first_failure_reason)        AS leakage_reason,
    COUNTIF(net_leakage_usd > 0)                                  AS lost_invoices,
    SUM(net_leakage_usd)                                          AS net_leakage_usd,
    SAFE_DIVIDE(COUNTIF(was_collected), COUNT(*))                 AS recovery_rate
  FROM saas_payments.vw_invoices
  WHERE failed_first_attempt OR has_chargeback
  GROUP BY leakage_reason
)
SELECT
  leakage_reason,
  lost_invoices,
  ROUND(net_leakage_usd, 0)                                                  AS net_leakage_usd,
  ROUND(SAFE_DIVIDE(net_leakage_usd, lost_invoices), 0)                      AS avg_lost_invoice_usd,
  IF(leakage_reason = 'Chargeback', NULL, ROUND(100 * recovery_rate, 1))     AS retry_recovery_pct,
  ROUND(100 * SAFE_DIVIDE(net_leakage_usd, SUM(net_leakage_usd) OVER ()), 1) AS share_pct,
  ROUND(100 * SAFE_DIVIDE(
    SUM(net_leakage_usd) OVER (ORDER BY net_leakage_usd DESC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW),
    SUM(net_leakage_usd) OVER ()), 1)                                        AS cumulative_share_pct
FROM reasons
ORDER BY net_leakage_usd DESC;


-- -------------------------------------------------------------------------------------
-- 3C. Plan x billing cycle: few annual renewals, large losses
-- -------------------------------------------------------------------------------------
WITH plans AS (
  SELECT
    subscription_plan,
    billing_cycle,
    COUNT(*)                                                         AS invoices,
    COUNTIF(failed_first_attempt)                                    AS failed_invoices,
    COUNTIF(first_failure_reason = 'Expired Card')                   AS expired_card_invoices,
    COUNTIF(payment_method IN ('Credit Card', 'Debit Card'))         AS card_invoices,
    SUM(invoice_amount_usd)                                          AS billed_usd,
    SUM(net_leakage_usd)                                             AS net_leakage_usd
  FROM saas_payments.vw_invoices
  GROUP BY subscription_plan, billing_cycle
)
SELECT
  subscription_plan,
  billing_cycle,
  invoices,
  ROUND(100 * SAFE_DIVIDE(failed_invoices, invoices), 1)                     AS failure_rate_pct,
  ROUND(100 * SAFE_DIVIDE(expired_card_invoices, card_invoices), 1)          AS expired_rate_on_cards_pct,
  ROUND(net_leakage_usd, 0)                                                  AS net_leakage_usd,
  ROUND(100 * SAFE_DIVIDE(net_leakage_usd, billed_usd), 1)                   AS leakage_pct_of_billed,
  ROUND(100 * SAFE_DIVIDE(net_leakage_usd, SUM(net_leakage_usd) OVER ()), 1) AS share_of_leakage_pct,
  RANK() OVER (PARTITION BY billing_cycle ORDER BY net_leakage_usd DESC)     AS rank_in_cycle
FROM plans
ORDER BY billing_cycle, rank_in_cycle;


-- -------------------------------------------------------------------------------------
-- 3D. Billing cycle roll-up on card payments: the expired-card effect in two rows
-- -------------------------------------------------------------------------------------
SELECT
  billing_cycle,
  COUNT(*)                                                                       AS card_invoices,
  ROUND(100 * SAFE_DIVIDE(COUNTIF(first_failure_reason = 'Expired Card'), COUNT(*)), 1) AS expired_card_rate_pct,
  ROUND(SUM(IF(first_failure_reason = 'Expired Card', net_leakage_usd, 0)), 0)   AS expired_card_leakage_usd
FROM saas_payments.vw_invoices
WHERE payment_method IN ('Credit Card', 'Debit Card')
GROUP BY billing_cycle
ORDER BY billing_cycle;


-- -------------------------------------------------------------------------------------
-- 3E. Month-over-month trend (dashboard trendline)
-- -------------------------------------------------------------------------------------
WITH monthly AS (
  SELECT
    invoice_month,
    COUNT(*)                                                      AS invoices,
    SUM(invoice_amount_usd)                                       AS billed_usd,
    SUM(net_leakage_usd)                                          AS net_leakage_usd,
    SAFE_DIVIDE(COUNTIF(failed_first_attempt), COUNT(*))          AS failure_rate
  FROM saas_payments.vw_invoices
  GROUP BY invoice_month
)
SELECT
  invoice_month,
  invoices,
  ROUND(billed_usd, 0)                                                        AS billed_usd,
  ROUND(100 * failure_rate, 1)                                                AS failure_rate_pct,
  ROUND(100 * (failure_rate - LAG(failure_rate) OVER (ORDER BY invoice_month)), 1) AS failure_rate_mom_pp,
  ROUND(net_leakage_usd, 0)                                                   AS net_leakage_usd,
  ROUND(100 * SAFE_DIVIDE(
    net_leakage_usd - LAG(net_leakage_usd) OVER (ORDER BY invoice_month),
    LAG(net_leakage_usd) OVER (ORDER BY invoice_month)), 1)                   AS leakage_mom_pct,
  ROUND(SUM(net_leakage_usd) OVER (ORDER BY invoice_month), 0)                AS cumulative_leakage_usd
FROM monthly
ORDER BY invoice_month;


-- -------------------------------------------------------------------------------------
-- 3F. Brazil credit cards by provider: same country, same method, different acquiring route
--     The June outage window is excluded so it cannot flatter the local route.
-- -------------------------------------------------------------------------------------
SELECT
  payment_provider,
  COUNT(*)                                                                       AS invoices,
  ROUND(100 * SAFE_DIVIDE(COUNTIF(failed_first_attempt), COUNT(*)), 1)           AS failure_rate_pct,
  ROUND(100 * SAFE_DIVIDE(COUNTIF(first_failure_reason = 'Do Not Honor'), COUNT(*)), 1) AS do_not_honor_rate_pct,
  ROUND(100 * SAFE_DIVIDE(COUNTIF(NOT was_collected), COUNT(*)), 1)              AS unrecovered_rate_pct,
  ROUND(SUM(IF(NOT was_collected, invoice_amount_usd, 0)), 0)                    AS unrecovered_usd
FROM saas_payments.vw_invoices
WHERE country = 'Brazil'
  AND payment_method = 'Credit Card'
  AND invoice_date NOT BETWEEN DATE '2026-06-09' AND DATE '2026-06-13'
GROUP BY payment_provider
ORDER BY unrecovered_rate_pct DESC;


-- -------------------------------------------------------------------------------------
-- 3G. Retry timing: does waiting help? (final recovery rate by timing of the first retry)
-- -------------------------------------------------------------------------------------
SELECT
  first_failure_reason,
  COUNTIF(first_retry_timing = 'Within 2 days')                                  AS early_invoices,
  ROUND(100 * SAFE_DIVIDE(
    COUNTIF(first_retry_timing = 'Within 2 days' AND was_collected),
    COUNTIF(first_retry_timing = 'Within 2 days')), 1)                           AS early_recovery_pct,
  COUNTIF(first_retry_timing = '5+ days later')                                  AS late_invoices,
  ROUND(100 * SAFE_DIVIDE(
    COUNTIF(first_retry_timing = '5+ days later' AND was_collected),
    COUNTIF(first_retry_timing = '5+ days later')), 1)                           AS late_recovery_pct,
  COUNTIF(first_retry_timing = 'No retry')                                       AS never_retried
FROM saas_payments.vw_invoices
WHERE failed_first_attempt
GROUP BY first_failure_reason
ORDER BY early_invoices + late_invoices DESC;


-- -------------------------------------------------------------------------------------
-- 3H. June spike: provider incident or trend?
-- -------------------------------------------------------------------------------------
SELECT
  payment_provider,
  IF(invoice_date BETWEEN DATE '2026-06-09' AND DATE '2026-06-13',
     'Outage window (9-13 Jun)', 'Rest of June')                                 AS period,
  COUNT(*)                                                                       AS invoices,
  ROUND(100 * SAFE_DIVIDE(COUNTIF(failed_first_attempt), COUNT(*)), 1)           AS failure_rate_pct,
  COUNTIF(first_failure_reason = 'Bank Timeout')                                 AS bank_timeouts,
  ROUND(SUM(net_leakage_usd), 0)                                                 AS net_leakage_usd
FROM saas_payments.vw_invoices
WHERE invoice_month = DATE '2026-06-01'
GROUP BY payment_provider, period
ORDER BY payment_provider, period;
