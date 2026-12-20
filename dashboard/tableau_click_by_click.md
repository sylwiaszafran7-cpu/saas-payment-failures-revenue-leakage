# Tableau Public: Click-by-Click Build Guide

Builds the one-page dashboard from `tableau_extract.csv` in five worksheets.
About 15 minutes if you paste the formulas and skip extra styling; allow more for a first build.

**How to read the steps:** *pill* = a field sitting on a shelf. *▾* = the small arrow on that pill. All expected numbers are with no filter applied and `Realisation Rate` at 75%.

---

## Step 1. Connect

1. Open Tableau Public (desktop app) > **Connect** > **Text file** > `tableau_extract.csv`.
2. Check that `Invoice Month` and `Transaction Date` show a calendar icon. If not, click the icon > **Date**.
3. Click **Sheet 1**.

Tableau turns `net_leakage_usd` into `Net Leakage Usd`, and so on. If your field names look different, use the names in your Data pane inside the formulas.

## Step 2. Parameter

Data pane **▾** (top right) > **Create Parameter**

| Setting | Value |
|---|---|
| Name | `Realisation Rate` |
| Data type | Float |
| Current value | `0.75` |
| Display format | Percentage, 0 decimals |
| Allowable values | Range: min `0.5`, max `1`, step `0.05` |

OK, then right-click the parameter > **Show Parameter**.

## Step 3. Calculated fields

**Analysis > Create Calculated Field.** Type the name, paste the formula, OK. Keep this order, because some fields use earlier ones.

**`Payment Success Rate`** (expected 81.1%)
```
SUM(IF [Status] <> "Failed" THEN 1 ELSE 0 END) / COUNT([Transaction Id])
```

**`Failure Rate`** (expected 10.8%)
```
SUM([Failed Invoice Count]) / SUM([Invoice Count])
```

**`Failure Rate (min 50 invoices)`** (same values as above; hides small cells once filters are used)
```
IF SUM([Invoice Count]) >= 50 THEN [Failure Rate] END
```

**`Retry Recovery Rate`** (expected 32.4%)
```
SUM([Recovered Invoice Count]) / SUM([Failed Invoice Count])
```

**`Gross Failed Volume`** (expected $1,584,217)
```
SUM(IF [Status] = "Failed" THEN [Amount Usd] ELSE 0 END)
```

**`Chargeback Rate`** (expected 0.71%)
```
SUM(IF [Status] = "Chargeback" THEN 1 ELSE 0 END) / SUM(IF [Status] <> "Failed" THEN 1 ELSE 0 END)
```

**`Leakage % of Billed`** (expected 10.5%)
```
SUM([Net Leakage Usd]) / SUM([Billed Usd])
```

**`Recoverable Revenue`** (expected $206,259)
```
SUM([Max Recoverable Usd]) * [Realisation Rate]
```

**`Leakage Share`** (expected 39.2% for Expired Card)
```
SUM([Net Leakage Usd]) / TOTAL(SUM([Net Leakage Usd]))
```

**`Highlight Max`** (returns "Largest" or "Other")
```
IF SUM([Net Leakage Usd]) = WINDOW_MAX(SUM([Net Leakage Usd])) THEN "Largest" ELSE "Other" END
```

**`Leakage MoM %`** (expected +109.2% for January 2026)
```
(SUM([Net Leakage Usd]) - LOOKUP(SUM([Net Leakage Usd]), -1)) / LOOKUP(SUM([Net Leakage Usd]), -1)
```

**Number formats.** Right-click each field > **Default Properties > Number Format**:
- Percentage, 1 decimal: the rates, `Leakage Share`, `Leakage MoM %`. Use 2 decimals for `Chargeback Rate`.
- Custom `$#,##0,"K"`: `Net Leakage Usd`, `Recoverable Revenue`.
- Custom `$0.00,,"M"`: `Billed Usd`, `Gross Failed Volume`.

---

## Step 4. Worksheets

On every sheet, set the toolbar's fit menu from **Standard** to **Entire View**.

### Sheet 1: `KPI`

| Shelf | What to drop |
|---|---|
| Marks type | **Text** |
| Filters | `Measure Names`. Click **None**, then tick `Billed Usd`, `Payment Success Rate`, `Gross Failed Volume`, `Net Leakage Usd`, `Chargeback Rate`, `Recoverable Revenue` |
| Columns | `Measure Names` |
| Rows | empty |
| Text (Label) | `Measure Values` |
| Color, Size, Tooltip | leave empty |

1. Put the pills in the **Measure Values** box in the order listed above.
2. Right-click each header > **Edit Alias**: `Billed revenue`, `Payment success rate`, `Gross failed volume`, `Net revenue leakage`, `Chargeback rate`, `Recoverable per year`.
3. Click **Text** > **Alignment** center, **Font** 21 bold.

**Check:** $5.56M, 81.1%, $1.58M, $584K, 0.71%, $206K.

### Sheet 2: `Heatmap`

| Shelf | What to drop |
|---|---|
| Marks type | **Square** |
| Columns | `Payment Method` |
| Rows | `Country` |
| Color | `Failure Rate (min 50 invoices)` |
| Label | `Failure Rate (min 50 invoices)` |
| Size | no field; drag the slider to maximum |
| Tooltip | `Invoice Count` (SUM), `Net Leakage Usd` (SUM) |
| Filters | `Country`, `Subscription Plan`, `Customer Segment`, `Invoice Month` (choose **Month / Year**). Select **All** in each |

1. **Color > Edit Colors** > palette **Custom Sequential** > click the color square > `#0E3D7E`. **Advanced** > tick **Start** > `0`.
2. `Country` **▾ > Sort** > **Field** > Descending > `Net Leakage Usd`, Sum.
3. On each of the four filter pills: **▾ > Apply to Worksheets > All Using This Data Source**.

**Check:** Brazil / Credit Card 25.3%, Germany / SEPA Direct Debit 17.9%, United States / PayPal 3.5%. First row: United States.

### Sheet 3: `Reasons`

| Shelf | What to drop |
|---|---|
| Marks type | **Bar** |
| Columns | `Net Leakage Usd` (SUM) |
| Rows | `Leakage Reason` |
| Color | `Highlight Max` |
| Label | `Net Leakage Usd` (SUM), then `Leakage Share` |
| Size | no field; slider slightly right of the middle |
| Tooltip | `Retry Recovery Rate` |
| Filters | `Leakage Reason` > untick **Null** |

1. Click **Sort descending** in the toolbar.
2. On the `Highlight Max` and `Leakage Share` pills: **▾ > Compute Using > Leakage Reason**.
3. **Color > Edit Colors:** Largest `#F47230`, Other `#257DE0`.
4. Right-click the bottom axis > untick **Show Header**.

| Check | Net leakage | Share | Retry recovery |
|---|---:|---:|---:|
| Expired Card | $229K | 39.2% | 6.7% |
| Insufficient Funds | $159K | 27.2% | 37.1% |
| Do Not Honor | $89K | 15.2% | 28.6% |
| Chargeback | $36K | 6.1% | 100%* |
| Fraud Block | $31K | 5.2% | 15.9% |

\* These payments were collected first and clawed back later, so the rate has no meaning here.

### Sheet 4: `Trend`

| Shelf | What to drop |
|---|---|
| Columns | `Invoice Month`. Then **▾** > the second **Month** (the one showing a year, such as "May 2015"), then **▾ > Discrete** |
| Rows | `Failure Rate`, then `Net Leakage Usd` (SUM) to its right |
| Filters | none to add; the four shared filters appear here by themselves |

| Marks card | Type | Color | Size | Label | Tooltip |
|---|---|---|---|---|---|
| `Failure Rate` | **Line** | no field, `#257DE0` | thin | `Failure Rate`; **Label > Marks to Label > Min/Max** | `Invoice Count` (SUM) |
| `SUM(Net Leakage Usd)` | **Bar** | `Highlight Max` | middle | `Net Leakage Usd` (SUM) | `Leakage MoM %` |

1. Colors for `Highlight Max`: Largest `#F47230`, Other `#257DE0`.
2. Right-click a month label > **Format** > Dates > **Custom** > `mmm`.
3. Right-click the June point on the line > **Annotate > Mark** > `PSP_B outage, 9-13 June`.
4. Leave the two charts stacked. Do not use a dual axis here.

| Check | Failure rate | Net leakage |
|---|---:|---:|
| Dec 2025 | 11.6% | $51K |
| Jan 2026 | 13.9% | $107K |
| Jun 2026 | 12.6% | $56K |
| Nov 2026 | 10.2% | $54K |

### Sheet 5: `Recovery`

| Shelf | What to drop |
|---|---|
| Columns | `Net Leakage Usd` (SUM), then `Recoverable Revenue` to its right |
| Rows | `Recovery Lever` |
| Filters | `Recovery Lever` > untick **Null** and **Not addressed** |

1. On the `Recoverable Revenue` pill: **▾ > Dual Axis**.
2. Right-click the top axis > **Synchronize Axis**. Then right-click each axis > untick **Show Header**.
3. If Tableau added `Measure Names` to **Color**, drag it off both Marks cards.

| Marks card | Type | Color | Size | Label | Tooltip |
|---|---|---|---|---|---|
| `SUM(Net Leakage Usd)` | **Bar** | no field, `#CCE3FD` | wide | `Net Leakage Usd` (SUM) | no change |
| `Recoverable Revenue` | **Bar** | no field, `#257DE0` | about half as wide | `Recoverable Revenue` | `Realisation Rate` |

4. `Recovery Lever` **▾ > Sort** > **Field** > Descending > `Recoverable Revenue`.

| Check | Lost today | 50% | **75%** | 100% |
|---|---:|---:|---:|---:|
| Card updater | $229K | $80K | **$120K** | $160K |
| Local acquiring (Brazil) | $59K | $27K | **$40K** | $54K |
| Smart retry timing | $205K | $26K | **$40K** | $53K |
| Mandate re-setup | $18K | $4K | **$6K** | $8K |
| **Total on the KPI card** | | $138K | **$206K** | $275K |

---

## Step 5. Assemble the dashboard

1. **Dashboard > New Dashboard**. Size > **Fixed size** > `1400` x `1000`. If **Phone** is listed on the left, **▾ > Delete Layout**.
2. Bottom left: click **Floating**.
3. Drag each item onto the canvas, select it, open the **Layout** tab and type its position and size:

| Item | x | y | w | h |
|---|---:|---:|---:|---:|
| Text: title and takeaway | 24 | 16 | 1352 | 58 |
| `KPI` (hide its title) | 24 | 122 | 1352 | 96 |
| `Heatmap` | 24 | 230 | 690 | 372 |
| `Reasons` | 726 | 230 | 650 | 372 |
| `Trend` | 24 | 614 | 690 | 322 |
| `Recovery` | 726 | 614 | 650 | 322 |
| Text: footer | 24 | 950 | 1352 | 36 |

4. **Filters:** select `Heatmap` > **▾ > Filters** > add each of the four. Set each to **▾ > Multiple Values (dropdown)** and place them in a row at y `76`, height `42`, width `160`, x `24`, `196`, `368`, `540`.
5. **Slider:** select `Recovery` > **▾ > Parameters > Realisation Rate**. Place at x `1180`, y `620`, w `186`, h `50`.
6. Delete any color legends.
7. **Click to filter:** select `Heatmap` > click the funnel icon (**Use as Filter**).

**Text to paste**

| Where | Text |
|---|---|
| Title, 19 pt bold | SaaS Payment Failures & Revenue Leakage |
| Takeaway, 11 pt | $584K of billed revenue leaked in 12 months. $206K a year is realistically recoverable, over half of it by keeping cards up to date. |
| `Heatmap` title | Brazilian credit cards fail most often and lose the most |
| `Reasons` title | Expired cards are the single largest source of leakage |
| `Trend` title | January renewals cost the most; the June outage barely mattered |
| `Recovery` title | Four fixes, in order of value |
| Footer, 9 pt | Synthetic data, Dec 2025 to Nov 2026. Net leakage = invoices never collected + chargebacks. Refunds excluded. |

**Colors**

| Element | Hex |
|---|---|
| Page background (**Format > Dashboard > Default shading**) | `#F4F5F7` |
| Sheet background (Layout tab > Background) | `#FFFFFF` |
| Text / secondary text | `#191919` / `#666666` |
| Main blue / pale blue / highlight | `#257DE0` / `#CCE3FD` / `#F47230` |

On a Mac, enter a hex code in the color window under the second tab (sliders) > **RGB Sliders**.

## Step 6. Publish

1. With no filters applied, compare the six KPIs with the numbers in Sheet 1.
2. Choose **Save to Tableau Public** (in the **File** or **Server** menu, depending on the version) and sign in. If Tableau asks for an extract: **Data** > your source > **Extract Data** > **Extract**, then save again.
3. In the browser, open the dashboard, click **Share** and copy the link.
4. Take a screenshot of the dashboard and save it as `dashboard_screenshot.png`.
