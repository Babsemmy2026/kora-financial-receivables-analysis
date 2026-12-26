# # Kora Financial Analysis: Receivables & Cash Collection

## Project Overview

**Business question: We made the sales. Where is the cash?**

This project investigates accounts receivable performance at Kora Financial, examining outstanding balances, overdue invoices, customer payment behaviour and cash collection efficiency across six branches.

Using MySQL for data extraction and analysis and Power BI for reporting, the project reconstructs invoice-level outstanding balances, evaluates receivables ageing and identifies areas requiring management attention.

The analysis covers the period **2022–2025**, with a reporting date of **31 December 2025**.

## Business Objectives

The analysis was designed to answer five key business questions:

1. How much revenue remains outstanding?
2. What proportion of receivables is overdue?
3. Which branches and customers account for the highest overdue exposure?
4. How effectively are customers meeting their payment terms?
5. Which outstanding invoices should receive priority during recovery activities?

## Tools & Technologies

- **MySQL 8.0:** Data extraction, transformation, aggregation and financial analysis.
- **Power BI:** Data modelling, DAX measures, interactive visualisation and dashboard development.
- **Excel/CSV:** Data inspection and preparation.

## Analytical Methodology

### 1. Receivables Reconstruction

Outstanding invoice balances were reconstructed using:

- Original invoice amounts
- Credit notes issued
- Payments allocated to invoices
- Cash refunds

The calculation was:

`Outstanding Balance = Invoice Amount - Credits Issued - Payments Allocated + Cash Refunds`

Only transactions dated on or before the reporting date were included.

Negative customer credit balances were kept separate from positive receivables to avoid understating the outstanding receivables position.

### 2. Receivables Ageing

Positive outstanding balances were classified into five ageing categories:

| Ageing Category | Days Past Due |
|---|---:|
| Not Overdue | 0 |
| 1–30 Days | 1–30 |
| 31–60 Days | 31–60 |
| 61–90 Days | 61–90 |
| Over 90 Days | More than 90 |

### 3. Payment Performance

Payment performance was evaluated across three payment-term categories:

- NET0
- NET30
- NET60

The analysis examined invoice clearance by due date, settlement delays and cash collection performance.

### 4. Recovery Prioritisation

Invoices overdue by more than 90 days were classified into recovery priority groups:

| Priority | Days Past Due |
|---|---:|
| Medium | 91–180 |
| High | 181–365 |
| Critical | More than 365 |

These categories are analytical recommendations designed to support recovery planning, rather than existing company policy.

## Key Findings

### 1. Receivables Exposure

| Metric | Result |
|---|---:|
| Positive Receivables | ₦2.747 billion |
| Overdue Receivables | ₦2.058 billion |
| Overdue Rate | 74.91% |
| Receivables Over 90 Days | ₦1.436 billion |

More than half of positive receivables (52.27%) were overdue by more than 90 days.

This indicates substantial collection exposure requiring management attention.

### 2. Branch Performance

All six branches recorded overdue rates above 70%.

Key observations:

- Kano recorded the highest overdue balance.
- Port Harcourt recorded the highest overdue rate.
- Lagos recorded the lowest overdue rate.

The findings suggest that collection challenges are not isolated to one branch.

### 3. Customer Concentration

The ten customers with the highest 90+ overdue balances accounted for approximately 26.35% of total 90+ overdue receivables.

Kora Customer 0434 had the highest exposure, with approximately ₦56.0 million outstanding across 58 invoices.

### 4. Recovery Priority

Of the 2,720 invoices overdue by more than 90 days:

| Priority | Invoices | Share |
|---|---:|---:|
| Critical | 2,012 | 73.97% |
| High | 411 | 15.11% |
| Medium | 297 | 10.92% |
| **Total** | **2,720** | **100%** |

The majority of the severely overdue invoice population falls into the Critical recovery category.

### 5. Payment Performance

Across NET0, NET30 and NET60 payment terms, only approximately 21–22% of matured invoices were fully cleared by their due dates.

Average settlement delays among late-settled invoices were approximately 41–42 days.

Payment performance was broadly similar across the three payment-term categories, providing insufficient evidence to recommend a blanket change to payment terms.

## Power BI Dashboard

The one-page interactive dashboard provides management with an overview of:

- Positive receivables and overdue exposure
- Receivables ageing distribution
- 90+ overdue receivables by branch
- Top ten customers by severely overdue balances
- Invoice distribution by recovery priority
- Invoice-level recovery register

Interactive slicers allow users to explore results by branch, customer and recovery priority.

<img width="645" height="376" alt="Screenshot 2026-12-26 162214" src="https://github.com/user-attachments/assets/4ae557e1-40e5-44ed-b753-66ff4ecb5ef7" />


## Business Recommendations

Based on the findings, the following actions are recommended:

1. **Prioritise critical invoices:** Focus recovery efforts on invoices overdue by more than 365 days.
2. **Strengthen customer-level follow-up:** Target customers with the highest outstanding balances and repeated overdue invoices.
3. **Improve branch accountability:** Monitor overdue exposure and recovery performance across all six branches.
4. **Introduce weekly recovery tracking:** Monitor opening balances, cash recovered, new overdue balances and closing balances.
5. **Review payment collection processes:** Investigate why most matured invoices are not fully cleared by their contractual due dates.
6. **Monitor collection performance:** Establish consistent recovery targets and review progress regularly.

## Project Deliverables

| Deliverable | Description |
|---|---|
| SQL Analysis | MySQL queries for receivables reconstruction, ageing and payment performance |
| Power BI Dashboard | Interactive one-page financial analysis dashboard |
| Methodology Documentation | Explanation of calculations, assumptions and analytical approach |
| Recommendations Report | Business recommendations based on the findings |

## Limitations

- The dataset is synthetic and represents a simulated business environment.
- The analysis is based on available transaction records and the reporting date of 31 December 2025.
- Customer payment behaviour is descriptive and does not establish causation.
- Historical opening receivables before the available dataset period are not included.
- Recovery priority classifications are analytical recommendations, not established company policy.
- Receivables are point-in-time balances and should not be added across reporting periods.

## Conclusion

The analysis shows that Kora Financial has a significant receivables collection challenge. With 74.91% of positive receivables overdue and ₦1.436 billion outstanding for more than 90 days, improving collection effectiveness should be a management priority.

The project demonstrates how financial transaction data can be transformed into actionable insights through SQL analysis, financial metric development and interactive Power BI reporting.

---

**Tools:** MySQL | Power BI | DAX | Excel

**Project Category:** Financial Analytics | Accounts Receivable | Cash Collection | Business Intelligence

