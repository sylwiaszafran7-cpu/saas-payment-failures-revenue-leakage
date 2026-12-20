# Business Requirements

**Project:** SaaS Payment Failures & Revenue Leakage Analysis
**Business owner (fictional):** VP Finance
**Data:** synthetic, see the note in the [README](../README.md)

## 1. Problem

Finance reports failed payment volume every month. The number is large, but nobody can say how much of it is really lost, why it fails, or what fixing it is worth. Payments, Finance and Customer Success each work from a different figure.

## 2. Objective

Agree on one definition of revenue leakage, explain where it comes from, and rank the fixes by annual dollar value.

## 3. Stakeholders and decisions

| Stakeholder | Decision this analysis supports |
|---|---|
| VP Finance | Approve or reject budget for payment recovery tools |
| Head of Payments | Choose routing, retry schedule and card updater priorities |
| Revenue Operations | Set the process for annual renewals |
| Customer Success | Decide which unpaid accounts get personal contact |

## 4. Business questions

| # | Question | Answered in |
|---|---|---|
| Q1 | How much billed revenue is lost after all retries? | `02`, queries 2A and 2B |
| Q2 | Does a failed payment lead to customer churn? | `02`, query 2C |
| Q3 | Which countries, methods, plans and reasons drive the loss? | `03`, queries 3A to 3D |
| Q4 | Is the trend structural, seasonal or a one-off? | `03`, queries 3E and 3H |
| Q5 | Do provider routing and retry timing change the result? | `03`, queries 3F and 3G |
| Q6 | How much can be recovered, and what should come first? | `04`, queries 4B to 4D |

## 5. Scope

**In scope:** subscription invoices issued 1 Dec 2025 to 30 Nov 2026, all countries and payment methods. The extract date is 15 Dec 2026, so November invoices have completed their retry cycle.

**Out of scope:** tax, currency effects, provider fees, voluntary churn drivers, cost of implementing the fixes.

## 6. Requirements

| ID | Requirement | Acceptance criterion |
|---|---|---|
| R1 | Leakage is measured per invoice, not per attempt | An invoice that fails twice is counted once |
| R2 | Recovered invoices are not leakage | An invoice collected on attempt 2 or 3 has leakage of $0 |
| R3 | Every raw row is accounted for | Removed rows are listed by cause and all checks in `01`, query 1E, return PASS |
| R4 | No double counting between fixes | Each unrecovered invoice belongs to exactly one lever |
| R5 | Estimates separate evidence from assumption | Each lever is marked as observed or assumed |
| R6 | The dashboard fits one page and supports a what-if | One realisation-rate control updates every recovery figure |

## 7. Assumptions to confirm with the business

1. Refunds are a commercial decision and do not count as payment leakage.
2. Chargebacks count as leakage in full; won disputes are not in the data.
3. An invoice still unpaid after the last retry is treated as lost. Manual collection is not recorded in this extract.
