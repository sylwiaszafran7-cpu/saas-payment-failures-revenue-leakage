/* =====================================================================================
   01 | DATA CLEANING & VALIDATION
   Project : SaaS Payment Failures & Revenue Leakage Analysis
   Dialect : BigQuery Standard SQL (views only, no DML, so it runs in the free sandbox)
   Input   : saas_payments.transactions_raw   (all columns loaded as STRING)
   Output  : saas_payments.vw_transactions_clean   grain = one payment ATTEMPT
             saas_payments.vw_invoices             grain = one INVOICE
   ===================================================================================== */


-- -------------------------------------------------------------------------------------
-- 1A. Profile the raw table: how dirty is it?
-- -------------------------------------------------------------------------------------
SELECT
  COUNT(*)                                                                    AS raw_rows,
  COUNT(*) - COUNT(DISTINCT transaction_id)                                   AS duplicate_rows,
  COUNTIF(STARTS_WITH(customer_id, 'TEST'))                                   AS internal_test_rows,
  COUNTIF(NULLIF(amount_usd, '') IS NULL)                                     AS null_amounts,
  COUNTIF(LOWER(status) = 'failed' AND NULLIF(failure_reason, '') IS NULL)    AS failed_without_reason,
  COUNTIF(REGEXP_CONTAINS(transaction_date, r'^\d{2}/\d{2}/\d{4}$'))          AS dates_in_ddmmyyyy,
  COUNT(DISTINCT country)                                                     AS country_spellings,
  COUNT(DISTINCT payment_method)                                              AS payment_method_spellings,
  COUNT(DISTINCT status)                                                      AS status_spellings
FROM saas_payments.transactions_raw;


-- -------------------------------------------------------------------------------------
-- 1B. Which labels need standardising?
-- -------------------------------------------------------------------------------------
SELECT 'country' AS field, country AS raw_value, COUNT(*) AS row_count
FROM saas_payments.transactions_raw
GROUP BY country
UNION ALL
SELECT 'payment_method' AS field, payment_method AS raw_value, COUNT(*) AS row_count
FROM saas_payments.transactions_raw
GROUP BY payment_method
ORDER BY field, row_count DESC;


-- -------------------------------------------------------------------------------------
-- 1C. Clean attempt-level view
--     Rules: R1 drop exact duplicates          R2 drop internal test rows
--            R3 standardise labels             R4 parse both date formats
--            R5 missing amount -> the customer's own price (constant during the year)
--            R6 missing failure reason -> reason on the invoice's other attempts,
--               otherwise 'Not Recorded'
--            R7 rows that still have no amount are excluded (and counted in 1E)
-- -------------------------------------------------------------------------------------
CREATE OR REPLACE VIEW saas_payments.vw_transactions_clean AS
WITH deduplicated AS (
  SELECT *
  FROM saas_payments.transactions_raw
  WHERE NOT STARTS_WITH(customer_id, 'TEST')                                  -- R2
  QUALIFY ROW_NUMBER() OVER (PARTITION BY transaction_id ORDER BY invoice_id) = 1  -- R1
),

standardised AS (
  SELECT
    transaction_id,
    invoice_id,
    customer_id,
    customer_segment,
    subscription_plan,
    billing_cycle,
    CASE                                                                      -- R3
      WHEN UPPER(TRIM(country)) IN ('DE', 'GERMANY')               THEN 'Germany'
      WHEN UPPER(TRIM(country)) IN ('BR', 'BRASIL', 'BRAZIL')      THEN 'Brazil'
      WHEN UPPER(TRIM(country)) IN ('US', 'USA', 'UNITED STATES')  THEN 'United States'
      WHEN UPPER(TRIM(country)) IN ('UK', 'UNITED KINGDOM')        THEN 'United Kingdom'
      ELSE TRIM(country)
    END                                                            AS country,
    CASE
      WHEN LOWER(REPLACE(payment_method, ' ', '')) = 'creditcard'  THEN 'Credit Card'
      ELSE TRIM(payment_method)
    END                                                            AS payment_method,
    payment_provider,
    SAFE_CAST(amount_usd AS NUMERIC)                               AS amount_usd,
    INITCAP(TRIM(status))                                          AS status,
    NULLIF(TRIM(failure_reason), '')                               AS failure_reason,
    LOWER(is_retry) = 'true'                                       AS is_retry,
    SAFE_CAST(attempt_number AS INT64)                             AS attempt_number,
    SAFE_CAST(                                                                -- R4
      REGEXP_REPLACE(transaction_date, r'^(\d{2})/(\d{2})/(\d{4})$', r'\3-\2-\1') AS DATE
    )                                                              AS transaction_date
  FROM deduplicated
),

repaired AS (
  SELECT
    s.* EXCEPT (amount_usd, failure_reason),
    COALESCE(s.amount_usd, MAX(s.amount_usd) OVER (PARTITION BY s.customer_id)) AS amount_usd,   -- R5
    CASE WHEN s.status = 'Failed' THEN                                                           -- R6
      COALESCE(s.failure_reason, MAX(s.failure_reason) OVER (PARTITION BY s.invoice_id), 'Not Recorded')
    END                                                                         AS failure_reason
  FROM standardised AS s
)

SELECT
  transaction_id, invoice_id, customer_id, customer_segment, subscription_plan, billing_cycle,
  country, payment_method, payment_provider, amount_usd, status, failure_reason,
  is_retry, attempt_number, transaction_date,
  status = 'Failed'                            AS is_failed,
  status IN ('Success', 'Refunded', 'Chargeback') AS is_authorised   -- money was collected at least once
FROM repaired
WHERE amount_usd IS NOT NULL;                                                 -- R7


-- -------------------------------------------------------------------------------------
-- 1D. Invoice-level view
--     One invoice can have up to three attempts. Leakage must be measured per INVOICE:
--     summing failed attempts counts the same money up to three times and also counts
--     money that a later retry collected.
-- -------------------------------------------------------------------------------------
CREATE OR REPLACE VIEW saas_payments.vw_invoices AS
WITH invoice_rollup AS (
  SELECT
    invoice_id, customer_id, customer_segment, subscription_plan, billing_cycle,
    country, payment_method, payment_provider,
    MAX(amount_usd)                                              AS invoice_amount_usd,
    MIN(transaction_date)                                        AS invoice_date,
    MAX(attempt_number)                                          AS attempts,
    LOGICAL_OR(is_failed AND attempt_number = 1)                 AS failed_first_attempt,
    MAX(IF(attempt_number = 1, failure_reason, NULL))            AS first_failure_reason,
    DATE_DIFF(MAX(IF(attempt_number = 2, transaction_date, NULL)),
              MAX(IF(attempt_number = 1, transaction_date, NULL)), DAY) AS days_to_first_retry,
    LOGICAL_OR(status = 'Chargeback')                            AS has_chargeback,
    LOGICAL_OR(status = 'Refunded')                              AS has_refund,
    LOGICAL_OR(is_authorised)                                    AS was_collected
  FROM saas_payments.vw_transactions_clean
  GROUP BY invoice_id, customer_id, customer_segment, subscription_plan, billing_cycle,
           country, payment_method, payment_provider
)

SELECT
  i.*,
  DATE_TRUNC(i.invoice_date, MONTH)                              AS invoice_month,
  -- Annualised value of the subscription behind the invoice
  i.invoice_amount_usd * IF(i.billing_cycle = 'Monthly', 12, 1)  AS customer_arr_usd,
  CASE
    WHEN i.has_chargeback           THEN 'Chargeback'
    WHEN i.has_refund               THEN 'Refunded'
    WHEN NOT i.was_collected        THEN 'Unrecovered'
    WHEN i.failed_first_attempt     THEN 'Recovered by retry'
    ELSE 'Paid first time'
  END                                                            AS invoice_outcome,
  CASE
    WHEN NOT i.failed_first_attempt THEN 'Not needed'
    WHEN i.days_to_first_retry IS NULL THEN 'No retry'
    WHEN i.days_to_first_retry <= 2 THEN 'Within 2 days'
    ELSE '5+ days later'
  END                                                            AS first_retry_timing,
  -- Net leakage: never collected, or collected and then clawed back.
  -- Refunds are a commercial decision, so they are reported separately.
  IF(i.has_chargeback OR NOT i.was_collected, i.invoice_amount_usd, 0) AS net_leakage_usd,
  LEAD(i.invoice_date) OVER (PARTITION BY i.customer_id ORDER BY i.invoice_date) IS NOT NULL
                                                                 AS customer_billed_again
FROM invoice_rollup AS i;


-- -------------------------------------------------------------------------------------
-- 1E. Reconciliation: every raw row must be accounted for, every check must be PASS
-- -------------------------------------------------------------------------------------
WITH raw_counts AS (
  SELECT
    COUNT(*)                                                                   AS raw_rows,
    COUNT(*) - COUNT(DISTINCT transaction_id)                                  AS duplicates,
    COUNT(DISTINCT IF(STARTS_WITH(customer_id, 'TEST'), transaction_id, NULL)) AS test_rows
  FROM saas_payments.transactions_raw
),
clean_counts AS (
  SELECT
    COUNT(*)                                                       AS clean_rows,
    COUNT(DISTINCT transaction_id)                                 AS clean_ids,
    COUNTIF(transaction_date IS NULL OR attempt_number IS NULL)    AS unparsed_rows,
    COUNTIF(is_failed AND failure_reason IS NULL)                  AS failed_no_reason,
    COUNTIF(NOT is_failed AND NOT is_authorised)                   AS unknown_status,
    COUNT(DISTINCT country)                                        AS countries,
    COUNT(DISTINCT invoice_id)                                     AS invoices
  FROM saas_payments.vw_transactions_clean
),
invoice_counts AS (
  SELECT COUNT(*) AS invoice_rows FROM saas_payments.vw_invoices
)
SELECT
  r.raw_rows,
  r.duplicates                                                     AS removed_duplicates,
  r.test_rows                                                      AS removed_test_rows,
  r.raw_rows - r.duplicates - r.test_rows - c.clean_rows           AS removed_no_amount,
  c.clean_rows,
  i.invoice_rows,
  IF(c.clean_rows = c.clean_ids, 'PASS', 'FAIL')                   AS check_unique_attempts,
  IF(c.invoices = i.invoice_rows, 'PASS', 'FAIL')                  AS check_one_row_per_invoice,
  IF(c.unparsed_rows = 0, 'PASS', 'FAIL')                          AS check_dates_and_attempts_parsed,
  IF(c.failed_no_reason = 0 AND c.unknown_status = 0, 'PASS', 'FAIL') AS check_status_and_reason,
  IF(c.countries = 8, 'PASS', 'FAIL')                              AS check_country_labels
FROM raw_counts AS r
CROSS JOIN clean_counts AS c
CROSS JOIN invoice_counts AS i;
