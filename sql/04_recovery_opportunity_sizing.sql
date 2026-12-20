/* =====================================================================================
   04 | RECOVERY OPPORTUNITY SIZING
   Question : How much of the leakage can we realistically win back, and what comes first?
   Input    : saas_payments.vw_invoices
   Output   : saas_payments.vw_recovery_opportunity   grain = one UNRECOVERED invoice

   HOW THE ESTIMATE WORKS
   1. Every unrecovered invoice goes to exactly ONE lever, so nothing is counted twice.
   2. Each lever has a maximum uplift:
        Card updater       70%       ASSUMPTION: share of expired cards a network updater refreshes
        Mandate re-setup   45%       ASSUMPTION: customers who re-sign a SEPA mandate when asked
        Local acquiring    OBSERVED: gap between local and cross-border routes in our own data
        Smart retry        OBSERVED: gap between retrying after 5+ days and the current timing
   3. Nobody achieves the maximum, so it is scaled by a realisation rate:
        conservative 50% | base 75% | stretch 100%
   4. Not counted: fraud blocks, expired vouchers, chargebacks, unrecorded reasons, and the
      one-off June outage. Implementation and provider costs are not deducted.
   ===================================================================================== */


-- -------------------------------------------------------------------------------------
-- 4A. Assign each unrecovered invoice to a lever and attach the maximum uplift
-- -------------------------------------------------------------------------------------
CREATE OR REPLACE VIEW saas_payments.vw_recovery_opportunity AS
WITH tagged AS (
  SELECT
    *,
    CASE
      WHEN payment_provider = 'PSP_B (Cross-border)'
       AND first_failure_reason = 'Bank Timeout'
       AND invoice_date BETWEEN DATE '2026-06-09' AND DATE '2026-06-13'  THEN 'Not addressed'
      WHEN first_failure_reason = 'Expired Card'                         THEN 'Card updater'
      WHEN first_failure_reason = 'Invalid Mandate'                      THEN 'Mandate re-setup'
      WHEN country = 'Brazil' AND payment_method = 'Credit Card'
       AND payment_provider = 'PSP_B (Cross-border)'
       AND first_failure_reason IN ('Do Not Honor', 'Insufficient Funds') THEN 'Local acquiring (Brazil)'
      WHEN first_failure_reason IN ('Insufficient Funds', 'Do Not Honor', 'Bank Timeout')
                                                                         THEN 'Smart retry timing'
      ELSE 'Not addressed'
    END AS recovery_lever
  FROM saas_payments.vw_invoices
  WHERE failed_first_attempt
),

-- Smart retry: final recovery rate by decline reason and timing of the first retry
timing_rates AS (
  SELECT
    first_failure_reason,
    first_retry_timing,
    SAFE_DIVIDE(COUNTIF(was_collected), COUNT(*)) AS recovery_rate
  FROM tagged
  WHERE recovery_lever = 'Smart retry timing'
  GROUP BY first_failure_reason, first_retry_timing
),
retry_uplift AS (
  -- Among invoices the current timing FAILED to recover, the share late timing would win back:
  -- (late rate - current rate) / (1 - current rate)
  SELECT
    cur.first_failure_reason,
    cur.first_retry_timing,
    GREATEST(0, SAFE_DIVIDE(late.recovery_rate - cur.recovery_rate, 1 - cur.recovery_rate)) AS uplift
  FROM timing_rates AS cur
  JOIN timing_rates AS late
    ON  late.first_failure_reason = cur.first_failure_reason
    AND late.first_retry_timing   = '5+ days later'
),

-- Local acquiring: unrecovered rate on the same two decline reasons, local vs cross-border
brazil_rates AS (
  SELECT
    payment_provider,
    SAFE_DIVIDE(
      COUNTIF(NOT was_collected AND first_failure_reason IN ('Do Not Honor', 'Insufficient Funds')),
      COUNT(*)) AS unrecovered_rate
  FROM saas_payments.vw_invoices
  WHERE country = 'Brazil' AND payment_method = 'Credit Card'
  GROUP BY payment_provider
),
routing_uplift AS (
  SELECT
    GREATEST(0, 1 - SAFE_DIVIDE(
      MAX(IF(payment_provider = 'PSP_C (Local LATAM)',  unrecovered_rate, NULL)),
      MAX(IF(payment_provider = 'PSP_B (Cross-border)', unrecovered_rate, NULL)))) AS uplift
  FROM brazil_rates
),

with_uplift AS (
  SELECT
    t.*,
    CASE t.recovery_lever
      WHEN 'Card updater'             THEN 0.70
      WHEN 'Mandate re-setup'         THEN 0.45
      WHEN 'Local acquiring (Brazil)' THEN CAST(ru.uplift AS FLOAT64)
      WHEN 'Smart retry timing'       THEN CAST(COALESCE(rt.uplift, 0) AS FLOAT64)
      ELSE 0.0
    END AS max_uplift_rate
  FROM tagged AS t
  CROSS JOIN routing_uplift AS ru
  LEFT JOIN retry_uplift AS rt
    ON  rt.first_failure_reason = t.first_failure_reason
    AND rt.first_retry_timing   = t.first_retry_timing
  WHERE NOT t.was_collected
)

SELECT
  invoice_id, customer_id, customer_segment, subscription_plan, billing_cycle, country,
  payment_method, payment_provider, invoice_date, first_failure_reason, first_retry_timing,
  customer_arr_usd,
  invoice_amount_usd                                        AS unrecovered_usd,
  recovery_lever,
  max_uplift_rate,
  CAST(invoice_amount_usd AS FLOAT64) * max_uplift_rate     AS max_recoverable_usd
FROM with_uplift;


-- -------------------------------------------------------------------------------------
-- 4B. Opportunity by lever, three scenarios (dashboard recovery chart)
-- -------------------------------------------------------------------------------------
WITH levers AS (
  SELECT
    recovery_lever,
    COUNT(*)                                   AS unrecovered_invoices,
    CAST(SUM(unrecovered_usd) AS FLOAT64)      AS unrecovered_usd,
    SUM(max_recoverable_usd)                   AS max_recoverable_usd
  FROM saas_payments.vw_recovery_opportunity
  GROUP BY recovery_lever
)
SELECT
  IF(recovery_lever = 'Not addressed', NULL,
     RANK() OVER (ORDER BY max_recoverable_usd DESC))                  AS priority,
  recovery_lever,
  unrecovered_invoices,
  ROUND(unrecovered_usd, 0)                                            AS unrecovered_usd,
  ROUND(100 * SAFE_DIVIDE(max_recoverable_usd, unrecovered_usd), 0)    AS blended_max_uplift_pct,
  ROUND(max_recoverable_usd * 0.50, 0)                                 AS conservative_usd,
  ROUND(max_recoverable_usd * 0.75, 0)                                 AS base_usd,
  ROUND(max_recoverable_usd * 1.00, 0)                                 AS stretch_usd,
  ROUND(100 * SAFE_DIVIDE(
    SUM(max_recoverable_usd) OVER (ORDER BY max_recoverable_usd DESC
                                   ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW),
    SUM(max_recoverable_usd) OVER ()), 0)                              AS cumulative_share_pct
FROM levers
ORDER BY max_recoverable_usd DESC;


-- -------------------------------------------------------------------------------------
-- 4C. Totals, as a share of leakage and of billed revenue
-- -------------------------------------------------------------------------------------
WITH opportunity AS (
  SELECT SUM(max_recoverable_usd) AS max_usd FROM saas_payments.vw_recovery_opportunity
),
baseline AS (
  SELECT
    CAST(SUM(net_leakage_usd) AS FLOAT64)    AS leakage_usd,
    CAST(SUM(invoice_amount_usd) AS FLOAT64) AS billed_usd
  FROM saas_payments.vw_invoices
),
scenarios AS (
  SELECT 'Conservative' AS scenario, 0.50 AS realisation
  UNION ALL SELECT 'Base', 0.75
  UNION ALL SELECT 'Stretch', 1.00
)
SELECT
  s.scenario,
  s.realisation,
  ROUND(o.max_usd * s.realisation, 0)                                  AS recoverable_usd_per_year,
  ROUND(100 * o.max_usd * s.realisation / b.leakage_usd, 1)            AS pct_of_net_leakage,
  ROUND(100 * o.max_usd * s.realisation / b.billed_usd, 2)             AS pct_of_billed
FROM scenarios AS s
CROSS JOIN opportunity AS o
CROSS JOIN baseline AS b
ORDER BY s.realisation;


-- -------------------------------------------------------------------------------------
-- 4D. Second-order effect: ARR kept because fewer monthly customers churn after a failure
--     = subscription ARR x chance the invoice is recovered x churn gap (see 02, query 2C)
--     Forward-looking (next 12 months). Reported next to 4C, never added to it.
-- -------------------------------------------------------------------------------------
WITH churn AS (
  SELECT
    SAFE_DIVIDE(COUNTIF(NOT was_collected AND NOT customer_billed_again), COUNTIF(NOT was_collected))
      - SAFE_DIVIDE(COUNTIF(was_collected AND NOT customer_billed_again), COUNTIF(was_collected)) AS churn_gap
  FROM saas_payments.vw_invoices
  WHERE billing_cycle = 'Monthly' AND invoice_month < DATE '2026-11-01'
)
SELECT
  ROUND(100 * MAX(c.churn_gap), 1)                                                       AS churn_gap_pp,
  ROUND(SUM(CAST(r.customer_arr_usd AS FLOAT64) * r.max_uplift_rate * 0.50 * c.churn_gap), 0) AS arr_kept_conservative_usd,
  ROUND(SUM(CAST(r.customer_arr_usd AS FLOAT64) * r.max_uplift_rate * 0.75 * c.churn_gap), 0) AS arr_kept_base_usd,
  ROUND(SUM(CAST(r.customer_arr_usd AS FLOAT64) * r.max_uplift_rate * 1.00 * c.churn_gap), 0) AS arr_kept_stretch_usd
FROM saas_payments.vw_recovery_opportunity AS r
CROSS JOIN churn AS c
WHERE r.billing_cycle = 'Monthly';
