"""
Synthetic billing data generator: SaaS Payment Failures & Revenue Leakage Analysis
----------------------------------------------------------------------------------
Creates data/transactions_raw.csv: one row per PAYMENT ATTEMPT for a fictional B2B
SaaS company, covering invoices issued 2025-12-01 to 2026-11-30 (extract date 2026-12-15).

Run once from the repository root:
    pip install numpy pandas
    python data/generate_transactions.py

The seed is fixed, so every run reproduces the numbers quoted in README.md.
All customers, providers and amounts are invented.
"""
from pathlib import Path

import numpy as np
import pandas as pd

SEED = 42
rng = np.random.default_rng(SEED)

START = pd.Timestamp("2025-12-01")
END = pd.Timestamp("2026-11-30")
N_CUSTOMERS = 2100

# --------------------------------------------------------------------------- #
# 1. Reference assumptions
# --------------------------------------------------------------------------- #
COUNTRIES = {
    "United States": 0.31, "United Kingdom": 0.14, "Germany": 0.17, "Brazil": 0.13,
    "France": 0.09, "Netherlands": 0.06, "Poland": 0.05, "Canada": 0.05,
}

# Payment method mix by country
METHODS = {
    "United States":  {"Credit Card": .56, "ACH": .22, "PayPal": .12, "Debit Card": .10},
    "United Kingdom": {"Credit Card": .55, "Debit Card": .30, "PayPal": .15},
    "Germany":        {"SEPA Direct Debit": .56, "Credit Card": .24, "PayPal": .20},
    "Brazil":         {"Credit Card": .72, "Boleto": .20, "PayPal": .08},
    "France":         {"Credit Card": .56, "SEPA Direct Debit": .34, "PayPal": .10},
    "Netherlands":    {"SEPA Direct Debit": .52, "Credit Card": .34, "PayPal": .14},
    "Poland":         {"Credit Card": .60, "Debit Card": .28, "PayPal": .12},
    "Canada":         {"Credit Card": .70, "Debit Card": .18, "PayPal": .12},
}

# plan -> (monthly list price, share of customers, annual-billing share, segment mix)
PLANS = {
    "Starter":    (49,   .42, .16, {"SMB": .96, "Mid-Market": .04}),
    "Growth":     (199,  .33, .24, {"SMB": .62, "Mid-Market": .38}),
    "Business":   (599,  .18, .34, {"SMB": .10, "Mid-Market": .68, "Enterprise": .22}),
    "Enterprise": (1499, .07, .48, {"Mid-Market": .12, "Enterprise": .88}),
}

# Base first-attempt failure rate and failure-reason mix by payment method
BASE_FAIL = {"Credit Card": .088, "Debit Card": .105, "PayPal": .052,
             "SEPA Direct Debit": .058, "ACH": .042, "Boleto": .155}
REASONS = {
    "Credit Card":       {"Insufficient Funds": .34, "Expired Card": .25, "Do Not Honor": .22, "Fraud Block": .11, "Bank Timeout": .08},
    "Debit Card":        {"Insufficient Funds": .54, "Expired Card": .17, "Do Not Honor": .15, "Fraud Block": .07, "Bank Timeout": .07},
    "PayPal":            {"Insufficient Funds": .50, "Do Not Honor": .18, "Fraud Block": .22, "Bank Timeout": .10},
    "SEPA Direct Debit": {"Insufficient Funds": .62, "Invalid Mandate": .26, "Bank Timeout": .12},
    "ACH":               {"Insufficient Funds": .72, "Bank Timeout": .28},
    "Boleto":            {"Voucher Expired": .86, "Bank Timeout": .14},
}

# Chance that a retry succeeds: (retried within 2 days, retried 5+ days later)
RETRY_SUCCESS = {
    "Insufficient Funds": (.15, .50),
    "Do Not Honor":       (.13, .31),
    "Bank Timeout":       (.62, .68),
    "Expired Card":       (.05, .06),
    "Fraud Block":        (.09, .10),
    "Invalid Mandate":    (.05, .07),
    "Voucher Expired":    (.34, .40),
}


def pick(d):
    keys = list(d)
    p = np.array(list(d.values()), dtype=float)
    return keys[rng.choice(len(keys), p=p / p.sum())]


# --------------------------------------------------------------------------- #
# 2. Customers
# --------------------------------------------------------------------------- #
customers = []
for i in range(N_CUSTOMERS):
    plan = pick({k: v[1] for k, v in PLANS.items()})
    list_price, _, annual_share, seg_mix = PLANS[plan]
    cycle = "Annual" if rng.random() < annual_share else "Monthly"
    country = pick(COUNTRIES)
    method = pick(METHODS[country])
    segment = pick(seg_mix)

    # Annual = 10x monthly (two months free). Enterprise deals are negotiated.
    price = list_price * (rng.uniform(.80, 1.30) if plan == "Enterprise" else 1)
    amount = round(price * (10 if cycle == "Annual" else 1), 2)

    # Provider routing
    if method == "PayPal":
        provider = "PSP_D (Wallet)"
    elif country == "Brazil":
        # INSIGHT: 70% of Brazilian cards are still acquired cross-border via PSP_B
        provider = "PSP_B (Cross-border)" if method == "Credit Card" and rng.random() < .70 else "PSP_C (Local LATAM)"
    elif country in ("United States", "Canada"):
        provider = "PSP_A (Global)" if rng.random() < .85 else "PSP_B (Cross-border)"
    else:
        provider = "PSP_A (Global)" if rng.random() < .68 else "PSP_B (Cross-border)"

    # 62% of customers exist at the start; the rest join during the year
    if cycle == "Monthly":
        first = START + pd.Timedelta(days=int(rng.integers(0, 31))) if rng.random() < .62 \
            else START + pd.Timedelta(days=int(rng.integers(31, 365)))
    else:
        # Annual renewals cluster in January and, to a lesser extent, November
        w = np.array([1.1, 2.7, 1.2, 1.0, .9, .8, .8, .7, .7, .9, 1.0, 1.5])
        m = rng.choice(12, p=w / w.sum())
        first = START + pd.DateOffset(months=int(m)) + pd.Timedelta(days=int(rng.integers(0, 28)))
    customers.append((f"CUST-{10001 + i}", segment, plan, cycle, country, method, provider, amount, first))


# --------------------------------------------------------------------------- #
# 3. Failure behaviour
# --------------------------------------------------------------------------- #
def first_attempt_failure(country, method, provider, cycle, date):
    """Return the failure reason of the first attempt, or None if it succeeds."""
    p = BASE_FAIL[method]
    mix = dict(REASONS[method])

    # INSIGHT 1: cross-border acquiring of Brazilian cards -> issuer declines
    if country == "Brazil" and method == "Credit Card" and provider.startswith("PSP_B"):
        p, mix["Do Not Honor"] = .30, 1.75
    # INSIGHT 2: German direct debit -> insufficient funds and broken mandates
    if country == "Germany" and method == "SEPA Direct Debit":
        p, mix = .175, {"Insufficient Funds": .58, "Invalid Mandate": .34, "Bank Timeout": .08}
    # INSIGHT 3: the card on file is up to a year old when an annual renewal is charged
    if cycle == "Annual" and "Expired Card" in mix:
        p += .085
        mix["Expired Card"] *= 4.2
    # INSIGHT 4: one-off PSP_B outage, 9-13 June 2026
    if provider.startswith("PSP_B") and pd.Timestamp("2026-06-09") <= date <= pd.Timestamp("2026-06-13"):
        p, mix = .72, {"Bank Timeout": .96, "Do Not Honor": .04}
    # Seasonality: tighter cash positions in December/January, mild summer dip
    p *= {12: 1.12, 1: 1.22, 2: 1.05, 7: .93, 8: .92}.get(date.month, 1.0)
    return pick(mix) if rng.random() < p else None


def settled_status(country, method, plan):
    """A successful payment can later be refunded or charged back."""
    cb = .003
    if method in ("Credit Card", "Debit Card", "PayPal"):
        cb = .0065
    if plan == "Starter" and country == "United States" and method in ("Credit Card", "PayPal"):
        cb = .022
    r = rng.random()
    return "Chargeback" if r < cb else "Refunded" if r < cb + .014 else "Success"


rows, inv_no = [], 0
for cust, segment, plan, cycle, country, method, provider, amount, first in customers:
    date = first
    while date <= END:
        inv_no += 1
        invoice = f"INV-{inv_no:06d}"
        base = (invoice, cust, segment, plan, cycle, country, method, provider, amount)
        reason = first_attempt_failure(country, method, provider, cycle, date)
        paid = reason is None
        rows.append((*base, settled_status(country, method, plan) if paid else "Failed",
                     reason, False, 1, date))

        # Current dunning policy: mostly "retry tomorrow", whatever the decline reason
        attempt, d = 1, date
        while not paid and attempt < 3 and rng.random() < (.91 if attempt == 1 else .62):
            attempt += 1
            fast = rng.random() < .68
            d = d + pd.Timedelta(days=int(rng.integers(1, 3) if fast else rng.integers(5, 8)))
            paid = rng.random() < RETRY_SUCCESS[reason][0 if fast else 1]
            rows.append((*base, settled_status(country, method, plan) if paid else "Failed",
                         None if paid else reason, True, attempt, d))

        if cycle == "Annual":
            break
        # Involuntary churn after an unrecovered invoice vs normal voluntary churn
        if rng.random() < (.011 if paid else .34):
            break
        date = date + pd.DateOffset(months=1)

cols = ["invoice_id", "customer_id", "customer_segment", "subscription_plan", "billing_cycle",
        "country", "payment_method", "payment_provider", "amount_usd", "status",
        "failure_reason", "is_retry", "attempt_number", "transaction_date"]
df = pd.DataFrame(rows, columns=cols).sort_values(["transaction_date", "invoice_id", "attempt_number"], ignore_index=True)
df.insert(0, "transaction_id", [f"TXN-{i:07d}" for i in range(1, len(df) + 1)])

# --------------------------------------------------------------------------- #
# 4. Realistic mess for 01_data_cleaning_and_validation.sql to fix
# --------------------------------------------------------------------------- #
df["transaction_date"] = df["transaction_date"].dt.strftime("%Y-%m-%d")
df["amount_usd"] = df["amount_usd"].map(lambda x: f"{x:.2f}")
df["is_retry"] = df["is_retry"].map({True: "true", False: "false"})


def sample(frac, mask=None):
    pool = df.index if mask is None else df.index[mask]
    return rng.choice(pool, size=int(len(pool) * frac), replace=False)


for raw, variants in {"Germany": ["DE", "germany", "Germany "], "Brazil": ["BR", "Brasil"],
                      "United States": ["USA", "US"], "United Kingdom": ["UK"]}.items():
    for i in sample(.05, df["country"] == raw):
        df.at[i, "country"] = variants[rng.integers(len(variants))]
for i in sample(.04, df["payment_method"] == "Credit Card"):
    df.at[i, "payment_method"] = ["credit card", "CreditCard"][rng.integers(2)]
for i in sample(.03):
    df.at[i, "status"] = df.at[i, "status"].upper()
for i in sample(.02):                                   # DD/MM/YYYY from a legacy export
    y, m, d_ = df.at[i, "transaction_date"].split("-")
    df.at[i, "transaction_date"] = f"{d_}/{m}/{y}"
df.loc[sample(.03, df["status"].str.lower() == "failed"), "failure_reason"] = None
df.loc[sample(.003), "amount_usd"] = None

dupes = df.loc[sample(.005)]                            # exact duplicates from a replayed webhook
tests = df.loc[sample(.0015)].copy()                    # internal QA transactions
tests["customer_id"] = "TEST-QA"
tests["invoice_id"] = [f"INV-TEST{i:02d}" for i in range(len(tests))]
tests["transaction_id"] = [f"TXN-TEST{i:03d}" for i in range(len(tests))]
tests["amount_usd"] = "1.00"
df = pd.concat([df, dupes, tests]).sort_values("transaction_id", kind="stable", ignore_index=True)

out = Path(__file__).resolve().parent / "transactions_raw.csv"
df.to_csv(out, index=False)
print(f"{len(df):,} rows, {df['customer_id'].nunique():,} customers -> {out}")
