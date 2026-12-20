# Tableau Public Dashboard Spec

**Audience:** VP Finance, Head of Payments. **Goal:** understand the loss, its causes and the priority fixes in under a minute.
**Build steps:** [tableau_click_by_click.md](tableau_click_by_click.md)
**Data source:** `tableau_extract.csv` (one file, no joins). Tableau Public cannot connect to BigQuery, so the file is exported from `sql/05_tableau_extract.sql`.

![Dashboard layout preview](layout_mockup.png)

## 1. Set-up

1. Connect > Text file > `tableau_extract.csv`. Set `Invoice Month` and `Transaction Date` to **Date**.
2. Tableau renames `net_leakage_usd` to `Net Leakage Usd` and so on. The formulas below use those names.
3. Use the **SUM** of the money fields. Each invoice amount sits on one row only, so sums are already correct.
4. Dashboard size: fixed **1400 x 1000**.

## 2. Parameter

| Name | Type | Range | Default | Format |
|---|---|---|---|---|
| `Realisation Rate` | Float | 0.50 to 1.00, step 0.05 | 0.75 | Percentage |

0.50 is the conservative case, 0.75 the base case and 1.00 the stretch case from `sql/04`.

## 3. Calculated fields

```
// Payment Success Rate
SUM(IF [Status] <> "Failed" THEN 1 ELSE 0 END) / COUNT([Transaction Id])
```
```
// Failure Rate
SUM([Failed Invoice Count]) / SUM([Invoice Count])
```
```
// Failure Rate (min 50 invoices)
IF SUM([Invoice Count]) >= 50 THEN [Failure Rate] END
```
```
// Retry Recovery Rate
SUM([Recovered Invoice Count]) / SUM([Failed Invoice Count])
```
```
// Gross Failed Volume
SUM(IF [Status] = "Failed" THEN [Amount Usd] ELSE 0 END)
```
```
// Chargeback Rate
SUM(IF [Status] = "Chargeback" THEN 1 ELSE 0 END)
/ SUM(IF [Status] <> "Failed" THEN 1 ELSE 0 END)
```
```
// Leakage % of Billed
SUM([Net Leakage Usd]) / SUM([Billed Usd])
```
```
// Recoverable Revenue
SUM([Max Recoverable Usd]) * [Realisation Rate]
```
```
// Highlight Max
IF SUM([Net Leakage Usd]) = WINDOW_MAX(SUM([Net Leakage Usd])) THEN "Largest" ELSE "Other" END
```
```
// Leakage MoM %
(SUM([Net Leakage Usd]) - LOOKUP(SUM([Net Leakage Usd]), -1)) / LOOKUP(SUM([Net Leakage Usd]), -1)
```

## 4. Layout

| Zone | x, y, width, height | Content |
|---|---|---|
| Header | 24, 20, 1352, 50 | Title and one-sentence takeaway |
| Filters | 24, 80, 676, 30 | Invoice Month, Country, Subscription Plan, Customer Segment |
| KPI row | 24, 122, 1352, 96 | Six KPIs in one row |
| Middle left | 24, 230, 690, 372 | Heatmap |
| Middle right | 726, 230, 650, 372 | Leakage by reason |
| Bottom left | 24, 614, 690, 322 | Monthly trend |
| Bottom right | 726, 614, 650, 322 | Recovery simulation and parameter slider |
| Footer | 24, 950, 1352, 40 | KPI definition, "synthetic data", GitHub link |

## 5. KPI cards

| Card | Measure | Expected, unfiltered | Context |
|---|---|---|---|
| Billed revenue | `SUM([Billed Usd])` | $5.56M | 13,132 invoices |
| Payment success rate | `[Payment Success Rate]` | 81.1% | of all attempts |
| Gross failed volume | `[Gross Failed Volume]` | $1.58M | counts repeat attempts |
| Net revenue leakage | `SUM([Net Leakage Usd])` | $584K | 10.5% of billed |
| Chargeback rate | `[Chargeback Rate]` | 0.71% | of collected invoices |
| Recoverable per year | `[Recoverable Revenue]` | $206K | at 75% realisation |

**Use the expected values as your test.** If a card differs with no filter applied, check the aggregation before going further.

## 6. Charts

### A. Heatmap: failure rate by country and payment method
- Columns `Payment Method`, Rows `Country`, Marks **Square**.
- Color and Label: `Failure Rate (min 50 invoices)`. Sequential blue, `#CCE3FD` to `#0E3D7E`.
- Sort countries by `SUM([Net Leakage Usd])`, descending.
- Tooltip: `<Country>, <Payment Method>` / `Failure rate: <Failure Rate>` / `Invoices: <SUM(Invoice Count)>` / `Net leakage: <SUM(Net Leakage Usd)>`

### B. Bar chart: leakage by reason
- Rows `Leakage Reason` (exclude Null), Columns `SUM([Net Leakage Usd])`, sorted descending.
- Color: `Highlight Max`, compute using Leakage Reason. Largest `#F47230`, Other `#257DE0`.
- Label: value and percent of total. Hide the axis.
- Tooltip: add `Retry recovery rate: <Retry Recovery Rate>`. It explains why expired cards cost so much: retries cannot fix them. Chargeback shows 100% because those payments were collected first and clawed back later.

### C. Monthly trend: two stacked panels
- Columns `MONTH([Invoice Month])` (continuous). Rows `[Failure Rate]` as a line, then `SUM([Net Leakage Usd])` as bars.
- Keep the two panels separate. A dual axis with two different units suggests a relationship that is not there.
- Annotate June 2026: "PSP_B outage, 9-13 June".
- Tooltip: add `Leakage MoM %`, compute using Table (across).

### D. Recovery simulation
- Rows `Recovery Lever` (exclude Null and "Not addressed"), sorted by `[Recoverable Revenue]`.
- Columns `SUM([Net Leakage Usd])` (pale, `#CCE3FD`) and `[Recoverable Revenue]` (solid, `#257DE0`, thinner bar). Dual axis, **Synchronize Axis** on. Both are dollars on the same scale.
- Show the `Realisation Rate` slider in the top-right corner of this card.
- Tooltip: `<Recovery Lever>` / `Lost today: <SUM(Net Leakage Usd)>` / `Recoverable: <Recoverable Revenue> at <Realisation Rate>`

## 7. Interaction

- Apply the four filters to **all worksheets using this data source**.
- Dashboard action: select a heatmap cell to filter the rest of the page. Clearing the selection shows all values.
- Chart headlines state the unfiltered finding. Put the neutral description in the subtitle so the chart stays correct when someone filters.

## 8. Style

| Element | Value |
|---|---|
| Background / cards | `#F4F5F7` / `#FFFFFF` with a `#E3E5E8` border |
| Text / secondary text | `#191919` / `#666666` |
| Main color / highlight | `#257DE0` / `#F47230` (one highlight per chart) |
| Font | Tableau Book; title 19 pt, KPI values 21 pt, body 10 pt |
| Gridlines | None; use direct labels |

## 9. Acceptance checks

- [ ] All six cards match section 5 with no filter applied
- [ ] Slider at 50% shows $138K, at 100% shows $275K
- [ ] "Synthetic data" is visible in the header or footer
- [ ] Save a 1400 x 1000 screenshot as `dashboard/dashboard_screenshot.png`
