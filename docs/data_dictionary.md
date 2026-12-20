# Data Dictionary & KPI Definitions

## Raw table: `transactions_raw`

One row per **payment attempt**, as exported (before cleaning). An invoice has one to three attempts.

| Column | Description | Example |
|---|---|---|
| `transaction_id` | Unique ID of the attempt | `TXN-0000001` |
| `invoice_id` | Invoice being charged; links retries to the first attempt | `INV-000973` |
| `customer_id` | Customer account | `CUST-10150` |
| `customer_segment` | SMB, Mid-Market, Enterprise | `SMB` |
| `subscription_plan` | Starter, Growth, Business, Enterprise | `Starter` |
| `billing_cycle` | Monthly or Annual (annual = 10x the monthly price) | `Monthly` |
| `country` | Billing country, 8 markets | `France` |
| `payment_method` | Credit Card, Debit Card, PayPal, SEPA Direct Debit, ACH, Boleto | `Credit Card` |
| `payment_provider` | Anonymised provider, `PSP_A` to `PSP_D` | `PSP_A (Global)` |
| `amount_usd` | Invoice amount in USD | `49.00` |
| `status` | Success, Failed, Refunded, Chargeback | `Success` |
| `failure_reason` | Decline reason, filled for failed attempts only | `Expired Card` |
| `is_retry` | `true` for attempts 2 and 3 | `false` |
| `attempt_number` | 1, 2 or 3 | `1` |
| `transaction_date` | Date of the attempt | `2025-12-01` |

### Data quality issues in the raw file

| Issue | Rows | Treatment |
|---|---|---|
| Exact duplicates | 75 | Removed |
| Internal test transactions | 22 | Removed |
| Missing amount | 45 | Filled from the customer's own price; 1 row could not be filled and was excluded |
| Failed with no reason | 84 | Filled from the invoice's other attempts, otherwise `Not Recorded` |
| Dates in DD/MM/YYYY | 302 | Parsed to DATE |
| Inconsistent labels | 16 country and 8 payment method spellings | Standardised to 8 and 6 |

Result: 15,106 raw rows, **15,008 clean attempts, 13,132 invoices**.

## KPI definitions

| KPI | Definition | Grain |
|---|---|---|
| Payment success rate | Authorised attempts / all attempts. Refunded and charged-back payments were authorised first, so they count as successful | Attempt |
| First-attempt failure rate | Invoices whose first attempt failed / all invoices | Invoice |
| Retry recovery rate | Invoices collected by a retry / invoices whose first attempt failed | Invoice |
| Gross failed volume | Sum of all failed attempts. Overstates the loss | Attempt |
| **Net revenue leakage** | Invoices never collected + chargebacks | Invoice |
| Chargeback rate | Charged-back invoices / collected invoices | Invoice |
| Recoverable revenue | Unrecovered amount x maximum uplift of the lever x realisation rate | Invoice |
| ARR | Monthly invoice x 12, or annual invoice x 1 | Customer |
