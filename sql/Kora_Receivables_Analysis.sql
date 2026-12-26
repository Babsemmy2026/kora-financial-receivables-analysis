/*
Kora People Analytics — Business Problem B
Receivables & Cash Collection Analysis
Reporting date: 2025-12-31
Database: korafinancial

Purpose:
  Reconstruct invoice-level outstanding balances and analyse receivables
  ageing, customer concentration, branch performance, payment terms and
  monthly receivables trends and matured-invoice settlement by payment term.

Balance definition:
  outstanding_balance = invoice_amount_ngn
                        - credits_issued
                        - payments_allocated
                        + cash_refunds

Important:
  1. Each one-to-many financial event table is aggregated separately before
     joining to invoices, preventing join fan-out.
  2. Only events dated on or before the reporting date are included.
  3. Positive balances are receivables; zero balances are settled; negative
     balances are customer credit positions and are reported separately.
  4. Monthly snapshot balances are point-in-time stocks and must not be added
     across months.
*/

USE korafinancial;

SET @reporting_date = DATE('2025-12-31');

/* ================================================================
   1. RECONSTRUCT INVOICE-LEVEL OUTSTANDING BALANCES
   ================================================================ */

DROP TEMPORARY TABLE IF EXISTS tmp_invoice_balances;

CREATE TEMPORARY TABLE tmp_invoice_balances AS
SELECT
    i.invoice_id, i.delivery_id, i.customer_id, i.branch_id,
    i.invoice_date, i.due_date, i.payment_term_id, i.invoice_amount_ngn,
    COALESCE(c.credits, 0) AS credits_issued_ngn,
    COALESCE(p.payments, 0) AS payments_allocated_ngn,
    COALESCE(r.refunds, 0) AS cash_refunded_ngn,
    i.invoice_amount_ngn - COALESCE(c.credits, 0)
        - COALESCE(p.payments, 0) + COALESCE(r.refunds, 0)
        AS outstanding_balance_ngn,
    GREATEST(DATEDIFF(@reporting_date, i.due_date), 0) AS days_past_due
FROM invoices i
LEFT JOIN (
    SELECT invoice_id, SUM(credit_amount_ngn) AS credits
    FROM credit_notes
    WHERE credit_date <= @reporting_date
    GROUP BY invoice_id
) c ON i.invoice_id = c.invoice_id
LEFT JOIN (
    SELECT pa.invoice_id, SUM(pa.allocated_amount_ngn) AS payments
    FROM payment_allocations pa
    JOIN cash_receipts cr ON pa.receipt_id = cr.receipt_id
    WHERE cr.receipt_date <= @reporting_date
    GROUP BY pa.invoice_id
) p ON i.invoice_id = p.invoice_id
LEFT JOIN (
    SELECT cn.invoice_id, SUM(cf.amount_ngn) AS refunds
    FROM cash_refunds cf
    JOIN credit_notes cn ON cf.credit_note_id = cn.credit_note_id
    WHERE cf.refund_date <= @reporting_date
    GROUP BY cn.invoice_id
) r ON i.invoice_id = r.invoice_id
WHERE i.invoice_date <= @reporting_date;

/* Validation: invoice count, unique IDs and balance reconciliation. */
SELECT
    COUNT(*) AS invoice_records,
    COUNT(DISTINCT invoice_id) AS unique_invoice_ids,
    ROUND(SUM(outstanding_balance_ngn), 2) AS net_outstanding_balance_ngn,
    ROUND(SUM(GREATEST(outstanding_balance_ngn, 0)), 2) AS positive_receivables_ngn,
    COUNT(CASE WHEN outstanding_balance_ngn = 0 THEN 1 END) AS settled_invoice_count,
    ROUND(SUM(GREATEST(-outstanding_balance_ngn, 0)), 2) AS customer_credit_positions_ngn
FROM tmp_invoice_balances;

/* Expected from the completed analysis:
   invoice_records = 30,194
   unique_invoice_ids = 30,194
   positive_receivables_ngn = 2,746,962,382.25
   net_outstanding_balance_ngn = 2,746,867,444.75
   The difference is attributable to negative invoice-level credit positions.
*/

/* Cache denominators before grouped analyses.
   MySQL cannot reopen the same temporary table twice in one statement.
   These session variables avoid that limitation in Sections 2 and 3.
*/
SET @total_positive_receivables_ngn = (
    SELECT SUM(outstanding_balance_ngn)
    FROM tmp_invoice_balances
    WHERE outstanding_balance_ngn > 0
);

SET @total_overdue_receivables_ngn = (
    SELECT SUM(outstanding_balance_ngn)
    FROM tmp_invoice_balances
    WHERE outstanding_balance_ngn > 0
      AND days_past_due > 0
);

/* ================================================================
   2. AGEING ANALYSIS — POSITIVE RECEIVABLES ONLY
   ================================================================ */

WITH ageing AS (
    SELECT *,
        CASE
            WHEN days_past_due = 0 THEN 'Not Overdue'
            WHEN days_past_due <= 30 THEN '1-30 Days'
            WHEN days_past_due <= 60 THEN '31-60 Days'
            WHEN days_past_due <= 90 THEN '61-90 Days'
            ELSE 'Over 90 Days'
        END AS ageing_category
    FROM tmp_invoice_balances
    WHERE outstanding_balance_ngn > 0
)
SELECT
    ageing_category,
    COUNT(*) AS invoice_count,
    ROUND(SUM(outstanding_balance_ngn), 2) AS outstanding_balance_ngn,
    ROUND(100 * SUM(outstanding_balance_ngn) /
        NULLIF(@total_positive_receivables_ngn, 0), 2)
        AS percentage_of_positive_receivables
FROM ageing
GROUP BY ageing_category
ORDER BY FIELD(ageing_category,
    'Not Overdue', '1-30 Days', '31-60 Days', '61-90 Days', 'Over 90 Days');
    
/* ================================================================
   3. CUSTOMER CONCENTRATION — OVERDUE POSITIVE RECEIVABLES
   ================================================================ */

SELECT
    c.customer_id,
    c.customer_name,
    ROUND(SUM(b.outstanding_balance_ngn), 2) AS overdue_balance_ngn,
    ROUND(
        100 * SUM(b.outstanding_balance_ngn)
        / NULLIF(@total_overdue_receivables_ngn, 0),
        2
    ) AS share_of_total_overdue
FROM tmp_invoice_balances b
INNER JOIN customers c
    ON b.customer_id = c.customer_id
WHERE b.outstanding_balance_ngn > 0
  AND b.days_past_due > 0
GROUP BY c.customer_id, c.customer_name
ORDER BY overdue_balance_ngn DESC
LIMIT 10;

/* ================================================================
   4. BRANCH PERFORMANCE
   ================================================================ */

SELECT
    br.branch_id,
    br.branch_name,
    ROUND(SUM(CASE WHEN b.outstanding_balance_ngn > 0
                   THEN b.outstanding_balance_ngn ELSE 0 END), 2)
        AS positive_receivables_ngn,
    ROUND(SUM(CASE WHEN b.outstanding_balance_ngn > 0
                    AND b.days_past_due > 0
                   THEN b.outstanding_balance_ngn ELSE 0 END), 2)
        AS overdue_receivables_ngn,
    ROUND(
        100 * SUM(CASE WHEN b.outstanding_balance_ngn > 0
                        AND b.days_past_due > 0
                       THEN b.outstanding_balance_ngn ELSE 0 END)
        / NULLIF(SUM(CASE WHEN b.outstanding_balance_ngn > 0
                          THEN b.outstanding_balance_ngn ELSE 0 END), 0),
        2
    ) AS overdue_percentage
FROM tmp_invoice_balances b
INNER JOIN branches br
    ON b.branch_id = br.branch_id
GROUP BY br.branch_id, br.branch_name
ORDER BY overdue_receivables_ngn DESC;

/* ================================================================
   5. PAYMENT TERMS ANALYSIS
   ================================================================ */

SELECT
    pt.payment_term_id,
    pt.term_days,
    pt.description,
    COUNT(*) AS positive_invoice_count,
    ROUND(SUM(b.outstanding_balance_ngn), 2)
        AS total_outstanding_ngn,
    ROUND(SUM(CASE WHEN b.days_past_due > 0
                   THEN b.outstanding_balance_ngn ELSE 0 END), 2)
        AS overdue_balance_ngn,
    ROUND(
        100 * SUM(CASE WHEN b.days_past_due > 0
                       THEN b.outstanding_balance_ngn ELSE 0 END)
        / NULLIF(SUM(b.outstanding_balance_ngn), 0),
        2
    ) AS overdue_percentage
FROM tmp_invoice_balances b
INNER JOIN payment_terms pt
    ON b.payment_term_id = pt.payment_term_id
WHERE b.outstanding_balance_ngn > 0
GROUP BY pt.payment_term_id, pt.term_days, pt.description
ORDER BY pt.term_days;

/* ================================================================
   6. MONTHLY RECEIVABLES TREND — SNAPSHOT DATA
   ================================================================ */

SELECT
    m.month_start,
    m.calendar_year,
    m.month_number,
    COUNT(CASE WHEN s.balance_ngn > 0 THEN s.invoice_id END)
        AS positive_invoice_count,
    ROUND(SUM(CASE WHEN s.balance_ngn > 0
                   THEN s.balance_ngn ELSE 0 END), 2)
        AS positive_receivables_ngn,
    ROUND(SUM(CASE WHEN s.balance_ngn > 0
                    AND s.days_past_due > 0
                   THEN s.balance_ngn ELSE 0 END), 2)
        AS overdue_receivables_ngn,
    ROUND(
        100 * SUM(CASE WHEN s.balance_ngn > 0
                        AND s.days_past_due > 0
                       THEN s.balance_ngn ELSE 0 END)
        / NULLIF(SUM(CASE WHEN s.balance_ngn > 0
                          THEN s.balance_ngn ELSE 0 END), 0),
        2
    ) AS overdue_percentage
FROM receivables_monthly_snapshot s
INNER JOIN months m
    ON s.snapshot_date = m.snapshot_date
GROUP BY m.month_start, m.calendar_year, m.month_number
ORDER BY m.month_start;

/* Year-end comparison: one December snapshot per year. */
SELECT
    m.calendar_year,
    COUNT(CASE WHEN s.balance_ngn > 0 THEN s.invoice_id END)
        AS positive_invoice_count,
    ROUND(SUM(CASE WHEN s.balance_ngn > 0
                   THEN s.balance_ngn ELSE 0 END), 2)
        AS positive_receivables_ngn,
    ROUND(SUM(CASE WHEN s.balance_ngn > 0
                    AND s.days_past_due > 0
                   THEN s.balance_ngn ELSE 0 END), 2)
        AS overdue_receivables_ngn,
    ROUND(
        100 * SUM(CASE WHEN s.balance_ngn > 0
                        AND s.days_past_due > 0
                       THEN s.balance_ngn ELSE 0 END)
        / NULLIF(SUM(CASE WHEN s.balance_ngn > 0
                          THEN s.balance_ngn ELSE 0 END), 0),
        2
    ) AS overdue_percentage
FROM receivables_monthly_snapshot s
INNER JOIN months m
    ON s.snapshot_date = m.snapshot_date
WHERE m.month_number = 12
GROUP BY m.calendar_year
ORDER BY m.calendar_year;

/* ================================================================
   7. EXECUTABLE VALIDATION TESTS
   Expected result for each test: 0 exceptions.
   ================================================================ */

/* Test 1: duplicate invoice IDs in reconstructed invoice table. */
SELECT 'Duplicate invoice IDs in reconstructed balances' AS test_name,
       COUNT(*) AS exception_count
FROM (
    SELECT invoice_id
    FROM tmp_invoice_balances
    GROUP BY invoice_id
    HAVING COUNT(*) > 1
) d;

/* Test 2: invoice balance arithmetic does not reconcile. */
SELECT 'Invoice balance arithmetic mismatch' AS test_name,
       COUNT(*) AS exception_count
FROM tmp_invoice_balances
WHERE ABS(
    outstanding_balance_ngn
    - (invoice_amount_ngn
       - credits_issued_ngn
       - payments_allocated_ngn
       + cash_refunded_ngn)
) > 0.01;

/* Test 3: invoices dated after the reporting date included in the balance table. */
SELECT 'Invoices after reporting date included' AS test_name,
       COUNT(*) AS exception_count
FROM tmp_invoice_balances
WHERE invoice_date > @reporting_date;

/* Test 4: monthly snapshot dates without a matching month dimension row. */
SELECT 'Snapshot dates missing from months dimension' AS test_name,
       COUNT(*) AS exception_count
FROM receivables_monthly_snapshot s
LEFT JOIN months m
    ON s.snapshot_date = m.snapshot_date
WHERE m.snapshot_date IS NULL;

/* Test 5: monthly snapshot duplicate invoice/date pairs. */
SELECT 'Duplicate invoice and snapshot-date pairs' AS test_name,
       COUNT(*) AS exception_count
FROM (
    SELECT snapshot_date, invoice_id
    FROM receivables_monthly_snapshot
    GROUP BY snapshot_date, invoice_id
    HAVING COUNT(*) > 1
) d;

/* ================================================================
   8. PAYMENT-HISTORY ANALYSIS — MATURED INVOICE SETTLEMENT BY TERM
   ================================================================

   Definition:
     Matured invoice = due_date on or before the reporting date.
     Fully settled = reconstructed outstanding balance is zero or negative.
     Still open = matured invoice with a positive outstanding balance.
     Settlement rate = fully settled matured invoices / all matured invoices.

   This is an as-of-date measure, not a lifetime settlement rate.
   Open invoices have not yet reached an observed final outcome.
*/

SELECT
    pt.payment_term_id,
    pt.term_days,
    pt.description AS payment_term,
    COUNT(*) AS matured_invoice_count,
    SUM(CASE WHEN b.outstanding_balance_ngn <= 0 THEN 1 ELSE 0 END)
        AS fully_settled_matured_invoices,
    SUM(CASE WHEN b.outstanding_balance_ngn > 0 THEN 1 ELSE 0 END)
        AS still_open_matured_invoices,
    ROUND(
        100.0 * SUM(CASE WHEN b.outstanding_balance_ngn <= 0 THEN 1 ELSE 0 END)
        / NULLIF(COUNT(*), 0),
        2
    ) AS matured_invoice_settlement_rate_pct
FROM tmp_invoice_balances b
INNER JOIN payment_terms pt
    ON b.payment_term_id = pt.payment_term_id
WHERE b.due_date <= @reporting_date
GROUP BY pt.payment_term_id, pt.term_days, pt.description
ORDER BY pt.term_days;

/* Expected result at 2025-12-31:
   NET0:  9,880 matured; 8,654 settled; 1,226 open; 87.59%
   NET30: 9,906 matured; 8,693 settled; 1,213 open; 87.75%
   NET60: 9,619 matured; 8,407 settled; 1,212 open; 87.40%
   Total: 29,405 matured; 25,754 settled; 3,651 open; 87.58%

   The settlement-rate range is 0.35 percentage points.
*/

/* Portfolio-level reconciliation for matured invoices. */
SELECT
    COUNT(*) AS matured_invoice_count,
    SUM(CASE WHEN outstanding_balance_ngn <= 0 THEN 1 ELSE 0 END)
        AS fully_settled_matured_invoices,
    SUM(CASE WHEN outstanding_balance_ngn > 0 THEN 1 ELSE 0 END)
        AS still_open_matured_invoices,
    ROUND(
        100.0 * SUM(CASE WHEN outstanding_balance_ngn <= 0 THEN 1 ELSE 0 END)
        / NULLIF(COUNT(*), 0),
        2
    ) AS matured_invoice_settlement_rate_pct
FROM tmp_invoice_balances
WHERE due_date <= @reporting_date;

/* ================================================================
   9. INVOICE SETTLEMENT TIMING AND CASH COLLECTION PERFORMANCE
   ================================================================

   Settlement date:
   First date cumulative cash allocations and credit notes,
   less cash refunds, equal or exceed the original invoice amount.

   Important:
   Settlement is not necessarily equivalent to full cash collection.
   Cash and credit-note adjustments are reported separately.
*/

DROP TEMPORARY TABLE IF EXISTS tmp_invoice_event_timeline;

CREATE TEMPORARY TABLE tmp_invoice_event_timeline AS

SELECT
    invoice_id,
    event_date,
    SUM(cash_allocated_ngn) AS cash_allocated_ngn,
    SUM(credit_issued_ngn) AS credit_issued_ngn,
    SUM(cash_refunded_ngn) AS cash_refunded_ngn,

    SUM(
        cash_allocated_ngn
        + credit_issued_ngn
        - cash_refunded_ngn
    ) AS net_balance_reduction_ngn

FROM (
    /* Cash allocations */
    SELECT
        pa.invoice_id,
        cr.receipt_date AS event_date,
        pa.allocated_amount_ngn AS cash_allocated_ngn,
        0 AS credit_issued_ngn,
        0 AS cash_refunded_ngn
    FROM payment_allocations pa
    INNER JOIN cash_receipts cr
        ON pa.receipt_id = cr.receipt_id
    INNER JOIN invoices i
        ON pa.invoice_id = i.invoice_id
    WHERE cr.receipt_date >= i.invoice_date
      AND cr.receipt_date <= @reporting_date

    UNION ALL

    /* Credit notes */
    SELECT
        cn.invoice_id,
        cn.credit_date AS event_date,
        0,
        cn.credit_amount_ngn,
        0
    FROM credit_notes cn
    INNER JOIN invoices i
        ON cn.invoice_id = i.invoice_id
    WHERE cn.credit_date >= i.invoice_date
      AND cn.credit_date <= @reporting_date

    UNION ALL

    /* Cash refunds */
    SELECT
        cn.invoice_id,
        cf.refund_date AS event_date,
        0,
        0,
        cf.amount_ngn
    FROM cash_refunds cf
    INNER JOIN credit_notes cn
        ON cf.credit_note_id = cn.credit_note_id
    INNER JOIN invoices i
        ON cn.invoice_id = i.invoice_id
    WHERE cf.refund_date >= i.invoice_date
      AND cf.refund_date <= @reporting_date

) events

GROUP BY
    invoice_id,
    event_date;


/* Calculate cumulative balance reduction for each invoice. */

DROP TEMPORARY TABLE IF EXISTS tmp_invoice_running_balance;

CREATE TEMPORARY TABLE tmp_invoice_running_balance AS
SELECT
    invoice_id,
    event_date,
    cash_allocated_ngn,
    credit_issued_ngn,
    cash_refunded_ngn,
    net_balance_reduction_ngn,

    SUM(net_balance_reduction_ngn) OVER (
        PARTITION BY invoice_id
        ORDER BY event_date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS cumulative_balance_reduction_ngn

FROM tmp_invoice_event_timeline
WHERE event_date <= @reporting_date;


/* Identify the first date each invoice was fully cleared. */

DROP TEMPORARY TABLE IF EXISTS tmp_invoice_first_clear;

CREATE TEMPORARY TABLE tmp_invoice_first_clear AS
SELECT
    e.invoice_id,
    MIN(e.event_date) AS first_clear_date
FROM tmp_invoice_running_balance e
INNER JOIN invoices i
    ON e.invoice_id = i.invoice_id
WHERE e.cumulative_balance_reduction_ngn
      >= i.invoice_amount_ngn
GROUP BY e.invoice_id;


/* ================================================================
   9A. INVOICE-LEVEL PAYMENT PERFORMANCE
   ================================================================ */

DROP TEMPORARY TABLE IF EXISTS tmp_invoice_payment_performance;

CREATE TEMPORARY TABLE tmp_invoice_payment_performance AS

SELECT
    b.invoice_id,
    b.customer_id,
    b.branch_id,
    b.payment_term_id,
    b.invoice_date,
    b.due_date,
    b.invoice_amount_ngn,
    b.outstanding_balance_ngn,

    fc.first_clear_date,

    CASE
        WHEN fc.first_clear_date IS NULL
            THEN 'Not Cleared by Reporting Date'
        WHEN fc.first_clear_date <= b.due_date
            THEN 'Cleared On or Before Due Date'
        ELSE 'Cleared After Due Date'
    END AS settlement_timing,

    CASE
        WHEN fc.first_clear_date IS NOT NULL
            THEN DATEDIFF(fc.first_clear_date, b.due_date)
        ELSE NULL
    END AS days_early_or_late,

    COALESCE(c.cash_by_due_ngn, 0)
        AS cash_collected_by_due_date_ngn,

    COALESCE(cr.credit_by_due_ngn, 0)
        AS credits_issued_by_due_date_ngn,

    COALESCE(r.refunds_by_due_ngn, 0)
        AS refunds_by_due_date_ngn

FROM tmp_invoice_balances b

LEFT JOIN tmp_invoice_first_clear fc
    ON b.invoice_id = fc.invoice_id

LEFT JOIN (
    SELECT
        pa.invoice_id,
        SUM(pa.allocated_amount_ngn) AS cash_by_due_ngn
    FROM payment_allocations pa
    INNER JOIN cash_receipts rc
        ON pa.receipt_id = rc.receipt_id
    INNER JOIN invoices i
        ON pa.invoice_id = i.invoice_id
    WHERE rc.receipt_date <= i.due_date
      AND rc.receipt_date <= @reporting_date
    GROUP BY pa.invoice_id
) c
    ON b.invoice_id = c.invoice_id

LEFT JOIN (
    SELECT
        invoice_id,
        SUM(credit_amount_ngn) AS credit_by_due_ngn
    FROM credit_notes cn
    INNER JOIN invoices i
        USING (invoice_id)
    WHERE cn.credit_date <= i.due_date
      AND cn.credit_date <= @reporting_date
    GROUP BY invoice_id
) cr
    ON b.invoice_id = cr.invoice_id

LEFT JOIN (
    SELECT
        cn.invoice_id,
        SUM(cf.amount_ngn) AS refunds_by_due_ngn
    FROM cash_refunds cf
    INNER JOIN credit_notes cn
        ON cf.credit_note_id = cn.credit_note_id
    INNER JOIN invoices i
        ON cn.invoice_id = i.invoice_id
    WHERE cf.refund_date <= i.due_date
      AND cf.refund_date <= @reporting_date
    GROUP BY cn.invoice_id
) r
    ON b.invoice_id = r.invoice_id;


/* ================================================================
   9B. ON-TIME VS LATE SETTLEMENT
   ================================================================ */

SELECT
    pt.payment_term_id,
    pt.term_days,
    pt.description,

    COUNT(*) AS matured_invoice_count,

    SUM(
        CASE
            WHEN p.settlement_timing =
                 'Cleared On or Before Due Date'
            THEN 1 ELSE 0
        END
    ) AS cleared_on_time,

    SUM(
        CASE
            WHEN p.settlement_timing =
                 'Cleared After Due Date'
            THEN 1 ELSE 0
        END
    ) AS cleared_late,

    SUM(
        CASE
            WHEN p.settlement_timing =
                 'Not Cleared by Reporting Date'
            THEN 1 ELSE 0
        END
    ) AS not_cleared,

    ROUND(
        100.0 * SUM(
            CASE
                WHEN p.settlement_timing =
                     'Cleared On or Before Due Date'
                THEN 1 ELSE 0
            END
        ) / COUNT(*),
        2
    ) AS on_time_settlement_rate_pct

FROM tmp_invoice_payment_performance p

INNER JOIN payment_terms pt
    ON p.payment_term_id = pt.payment_term_id

WHERE p.due_date <= @reporting_date

GROUP BY
    pt.payment_term_id,
    pt.term_days,
    pt.description

ORDER BY pt.term_days;


/* ================================================================
   9C. DELAY IN DAYS FOR LATE-SETTLED INVOICES
   ================================================================ */

SELECT
    pt.payment_term_id,
    pt.term_days,

    COUNT(*) AS late_settled_invoice_count,

    ROUND(AVG(p.days_early_or_late), 1)
        AS average_days_late,

    MIN(p.days_early_or_late) AS minimum_days_late,
    MAX(p.days_early_or_late) AS maximum_days_late

FROM tmp_invoice_payment_performance p

INNER JOIN payment_terms pt
    ON p.payment_term_id = pt.payment_term_id

WHERE p.settlement_timing = 'Cleared After Due Date'
  AND p.due_date <= @reporting_date

GROUP BY
    pt.payment_term_id,
    pt.term_days

ORDER BY pt.term_days;

/* ================================================================
   9D. CASH COLLECTED BY INVOICE DUE DATE
   ================================================================
   Cash collection rate = cash allocated on/before due date divided by
   gross invoice value for matured invoices. Credits are shown separately;
   this is not the same as the full-clearance rate in Section 9B.
   ================================================================ */

SELECT
    pt.payment_term_id,
    pt.term_days,

    COUNT(*) AS matured_invoice_count,

    ROUND(SUM(p.invoice_amount_ngn), 2)
        AS matured_invoice_value_ngn,

    ROUND(SUM(p.cash_collected_by_due_date_ngn), 2)
        AS cash_collected_by_due_date_ngn,

    ROUND(SUM(p.credits_issued_by_due_date_ngn), 2)
        AS credits_issued_by_due_date_ngn,

    ROUND(SUM(p.refunds_by_due_date_ngn), 2)
        AS refunds_by_due_date_ngn,

    ROUND(
        100.0 * SUM(p.cash_collected_by_due_date_ngn)
        / NULLIF(SUM(p.invoice_amount_ngn), 0),
        2
    ) AS cash_collection_rate_by_due_date_pct

FROM tmp_invoice_payment_performance p

INNER JOIN payment_terms pt
    ON p.payment_term_id = pt.payment_term_id

WHERE p.due_date <= @reporting_date

GROUP BY
    pt.payment_term_id,
    pt.term_days

ORDER BY pt.term_days;

DROP TEMPORARY TABLE IF EXISTS tmp_90plus_total;

CREATE TEMPORARY TABLE tmp_90plus_total AS
SELECT
    SUM(outstanding_balance_ngn) AS total_90_plus_balance
FROM tmp_invoice_balances
WHERE outstanding_balance_ngn > 0
  AND days_past_due > 90;

-- Select customer ranking
SELECT
    c.customer_id,
    c.customer_name,
    COUNT(*) AS invoices_over_90_days,

    ROUND(SUM(b.outstanding_balance_ngn), 2)
        AS over_90_days_balance_ngn,

    ROUND(
        100 * SUM(b.outstanding_balance_ngn)
        / NULLIF(t.total_90_plus_balance, 0),
        2
    ) AS share_of_total_90_plus_balance

FROM tmp_invoice_balances b

INNER JOIN customers c
    ON b.customer_id = c.customer_id

CROSS JOIN tmp_90plus_total t

WHERE b.outstanding_balance_ngn > 0
  AND b.days_past_due > 90

GROUP BY
    c.customer_id,
    c.customer_name,
    t.total_90_plus_balance

ORDER BY over_90_days_balance_ngn DESC

LIMIT 10;

/* ================================================================
   10. 90+ DAY CUSTOMER RANKING AND INVOICE-LEVEL RECOVERY DETAIL
   ================================================================ */

/* Cache the denominator in a separate temporary table.
   MySQL cannot reopen the same temporary table twice in one statement. */
DROP TEMPORARY TABLE IF EXISTS tmp_90plus_total;

CREATE TEMPORARY TABLE tmp_90plus_total AS
SELECT
    SUM(outstanding_balance_ngn) AS total_90_plus_balance
FROM tmp_invoice_balances
WHERE outstanding_balance_ngn > 0
  AND days_past_due > 90;

/* Top 10 customers ranked by 90+ day overdue balance. */
SELECT
    c.customer_id,
    c.customer_name,
    COUNT(*) AS invoices_over_90_days,
    ROUND(SUM(b.outstanding_balance_ngn), 2)
        AS over_90_days_balance_ngn,
    ROUND(
        100 * SUM(b.outstanding_balance_ngn)
        / NULLIF(t.total_90_plus_balance, 0),
        2
    ) AS share_of_total_90_plus_balance
FROM tmp_invoice_balances b
INNER JOIN customers c
    ON b.customer_id = c.customer_id
CROSS JOIN tmp_90plus_total t
WHERE b.outstanding_balance_ngn > 0
  AND b.days_past_due > 90
GROUP BY
    c.customer_id,
    c.customer_name,
    t.total_90_plus_balance
ORDER BY over_90_days_balance_ngn DESC
LIMIT 10;

/* Full invoice-level recovery list with proposed priority bands.
   Priority bands are analytical recommendations, not existing policy. */
SELECT
    b.invoice_id,
    c.customer_id,
    c.customer_name,
    br.branch_id,
    br.branch_name,
    b.invoice_date,
    b.due_date,
    b.days_past_due,
    ROUND(b.outstanding_balance_ngn, 2)
        AS outstanding_balance_ngn,
    CASE
        WHEN b.days_past_due > 365 THEN 'Critical'
        WHEN b.days_past_due > 180 THEN 'High'
        ELSE 'Medium'
    END AS recovery_priority
FROM tmp_invoice_balances b
INNER JOIN customers c
    ON b.customer_id = c.customer_id
INNER JOIN branches br
    ON b.branch_id = br.branch_id
WHERE b.outstanding_balance_ngn > 0
  AND b.days_past_due > 90
ORDER BY
    CASE
        WHEN b.days_past_due > 365 THEN 1
        WHEN b.days_past_due > 180 THEN 2
        ELSE 3
    END,
    b.outstanding_balance_ngn DESC,
    b.days_past_due DESC;

/* Summary of invoice count and balance by recovery priority. */
SELECT
    CASE
        WHEN days_past_due > 365 THEN 'Critical'
        WHEN days_past_due > 180 THEN 'High'
        ELSE 'Medium'
    END AS recovery_priority,
    COUNT(*) AS invoice_count,
    ROUND(SUM(outstanding_balance_ngn), 2)
        AS outstanding_balance_ngn,
    ROUND(
        100 * SUM(outstanding_balance_ngn)
        / NULLIF(@total_90_plus_balance_ngn, 0),
        2
    ) AS share_of_90_plus_balance_pct
FROM tmp_invoice_balances
CROSS JOIN (
    SELECT @total_90_plus_balance_ngn := total_90_plus_balance
    FROM tmp_90plus_total
) totals
WHERE outstanding_balance_ngn > 0
  AND days_past_due > 90
GROUP BY recovery_priority
ORDER BY FIELD(recovery_priority, 'Critical', 'High', 'Medium');


/* ================================================================
   11. BRANCH RECOVERY SCORECARD — 31 DECEMBER 2025
   ================================================================ */

SELECT
    br.branch_id,
    br.branch_name,
    COUNT(CASE
        WHEN b.outstanding_balance_ngn > 0 THEN 1
    END) AS outstanding_invoice_count,
    ROUND(SUM(CASE
        WHEN b.outstanding_balance_ngn > 0
        THEN b.outstanding_balance_ngn ELSE 0
    END), 2) AS total_outstanding_ngn,
    ROUND(SUM(CASE
        WHEN b.outstanding_balance_ngn > 0
         AND b.days_past_due > 0
        THEN b.outstanding_balance_ngn ELSE 0
    END), 2) AS overdue_balance_ngn,
    ROUND(
        100 * SUM(CASE
            WHEN b.outstanding_balance_ngn > 0
             AND b.days_past_due > 0
            THEN b.outstanding_balance_ngn ELSE 0
        END)
        / NULLIF(SUM(CASE
            WHEN b.outstanding_balance_ngn > 0
            THEN b.outstanding_balance_ngn ELSE 0
        END), 0),
        2
    ) AS overdue_rate_pct,
    ROUND(SUM(CASE
        WHEN b.outstanding_balance_ngn > 0
         AND b.days_past_due > 90
        THEN b.outstanding_balance_ngn ELSE 0
    END), 2) AS over_90_days_balance_ngn,
    ROUND(SUM(CASE
        WHEN b.outstanding_balance_ngn > 0
         AND b.days_past_due > 365
        THEN b.outstanding_balance_ngn ELSE 0
    END), 2) AS critical_balance_ngn,
    COUNT(CASE
        WHEN b.outstanding_balance_ngn > 0
         AND b.days_past_due > 365
        THEN 1
    END) AS critical_invoice_count,
    ROUND(
        100 * SUM(CASE
            WHEN b.outstanding_balance_ngn > 0
             AND b.days_past_due > 90
            THEN b.outstanding_balance_ngn ELSE 0
        END)
        / NULLIF(t.total_90_plus_balance, 0),
        2
    ) AS share_of_total_90_plus_balance_pct
FROM tmp_invoice_balances b
INNER JOIN branches br
    ON b.branch_id = br.branch_id
CROSS JOIN tmp_90plus_total t
GROUP BY
    br.branch_id,
    br.branch_name,
    t.total_90_plus_balance
ORDER BY over_90_days_balance_ngn DESC;


/* ================================================================
   12. WEEKLY BRANCH RECOVERY TRACKING
   ================================================================

   This is a forward-looking operational log. The source dataset contains
   a 31-Dec-2025 snapshot, not historical weekly recovery activity.
   Do not populate prior weeks with estimated values.

   Record one row per branch per week. Opening and closing balances must
   use the same 90+ day receivables definition. New 90+ balances are
   invoices newly entering the 90+ bucket during the week. Cash recovered
   must relate to invoices that were already in the opening 90+ portfolio.
   Non-cash reductions include approved credit notes/write-offs applied
   to that opening portfolio. Other adjustments are signed values:
   positive increases exposure; negative decreases exposure.
*/

CREATE TABLE IF NOT EXISTS branch_weekly_recovery (
    recovery_id INT AUTO_INCREMENT PRIMARY KEY,
    branch_id VARCHAR(10) NOT NULL,
    week_ending DATE NOT NULL,
    opening_90_plus_balance_ngn DECIMAL(18,2) NOT NULL DEFAULT 0,
    cash_recovered_ngn DECIMAL(18,2) NOT NULL DEFAULT 0,
    non_cash_reductions_ngn DECIMAL(18,2) NOT NULL DEFAULT 0,
    new_90_plus_balance_ngn DECIMAL(18,2) NOT NULL DEFAULT 0,
    other_adjustments_ngn DECIMAL(18,2) NOT NULL DEFAULT 0,
    closing_90_plus_balance_ngn DECIMAL(18,2) NOT NULL DEFAULT 0,
    recovery_target_ngn DECIMAL(18,2) NOT NULL DEFAULT 0,
    recorded_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_branch_week (branch_id, week_ending),
    KEY ix_recovery_week (week_ending)
);

ALTER TABLE branch_weekly_recovery
ADD COLUMN non_cash_reductions_ngn DECIMAL(18,2) NOT NULL DEFAULT 0
AFTER cash_recovered_ngn,
ADD COLUMN other_adjustments_ngn DECIMAL(18,2) NOT NULL DEFAULT 0
AFTER new_90_plus_balance_ngn;

/* Weekly monitoring output.
   A zero reconciliation difference means the recorded closing balance
   agrees with the movement bridge:
   opening - cash - non-cash reductions + new 90+ + other adjustments. */
SELECT
    branch_id,
    week_ending,
    opening_90_plus_balance_ngn,
    cash_recovered_ngn,
    non_cash_reductions_ngn,
    new_90_plus_balance_ngn,
    other_adjustments_ngn,
    closing_90_plus_balance_ngn,
    recovery_target_ngn,
    ROUND(
        100 * cash_recovered_ngn / NULLIF(recovery_target_ngn, 0),
        2
    ) AS target_achievement_pct,
    ROUND(
        opening_90_plus_balance_ngn
        - cash_recovered_ngn
        - non_cash_reductions_ngn
        + new_90_plus_balance_ngn
        + other_adjustments_ngn
        - closing_90_plus_balance_ngn,
        2
    ) AS reconciliation_difference_ngn
FROM branch_weekly_recovery
ORDER BY week_ending DESC, branch_id;

/* Suggested monitoring triggers for management review (not company policy):
   - Target achievement below 80%: review branch recovery actions.
   - Critical debt (>365 days): escalate individual recovery cases.
   - Rising new 90+ balances: investigate collection delays and controls.
   - Non-zero reconciliation difference: investigate missing/misclassified
     movements before using the weekly scorecard.
*/


/* ================================================================
   10. REQUIRED REUSABLE OBJECT: RECEIVABLES AGEING PROCEDURE
   ================================================================

   Usage examples:
     CALL usp_ReceivablesAging('2025-12-31', NULL);
     CALL usp_ReceivablesAging('2025-12-31', 'BR5');
     CALL usp_ReceivablesAging('2025-06-15', NULL);

   The procedure returns open positive balances and negative customer-credit
   positions. Fully settled invoices (zero balance) are excluded.
   Each event stream is aggregated independently before joining to invoices.
*/

DROP PROCEDURE IF EXISTS usp_ReceivablesAging;

DELIMITER //

CREATE PROCEDURE usp_ReceivablesAging(
    IN p_AsOfDate DATE,
    IN p_BranchID VARCHAR(20)
)
BEGIN
    IF p_AsOfDate IS NULL OR p_AsOfDate NOT BETWEEN '2022-01-01' AND '2025-12-31' THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Invalid reporting date';
    END IF;

    IF p_BranchID IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM branches WHERE branch_id = p_BranchID
    ) THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Unknown branch ID';
    END IF;

    WITH balances AS (
        SELECT
            i.*,
            c.customer_name,
            br.branch_name,
            COALESCE(cr.credits, 0) AS credits_issued_ngn,
            COALESCE(pa.payments, 0) AS payments_allocated_ngn,
            COALESCE(rf.refunds, 0) AS cash_refunded_ngn,
            i.invoice_amount_ngn
                - COALESCE(cr.credits, 0)
                - COALESCE(pa.payments, 0)
                + COALESCE(rf.refunds, 0) AS outstanding_balance_ngn
        FROM invoices i
        JOIN customers c ON i.customer_id = c.customer_id
        JOIN branches br ON i.branch_id = br.branch_id
        LEFT JOIN (
            SELECT invoice_id, SUM(credit_amount_ngn) AS credits
            FROM credit_notes
            WHERE credit_date <= p_AsOfDate
            GROUP BY invoice_id
        ) cr ON i.invoice_id = cr.invoice_id
        LEFT JOIN (
            SELECT pa.invoice_id, SUM(pa.allocated_amount_ngn) AS payments
            FROM payment_allocations pa
            JOIN cash_receipts rc ON pa.receipt_id = rc.receipt_id
            WHERE rc.receipt_date <= p_AsOfDate
            GROUP BY pa.invoice_id
        ) pa ON i.invoice_id = pa.invoice_id
        LEFT JOIN (
            SELECT cn.invoice_id, SUM(cf.amount_ngn) AS refunds
            FROM cash_refunds cf
            JOIN credit_notes cn ON cf.credit_note_id = cn.credit_note_id
            WHERE cf.refund_date <= p_AsOfDate
            GROUP BY cn.invoice_id
        ) rf ON i.invoice_id = rf.invoice_id
        WHERE i.invoice_date <= p_AsOfDate
          AND (p_BranchID IS NULL OR i.branch_id = p_BranchID)
    )
    SELECT
        invoice_id, customer_id, customer_name,
        branch_id, branch_name, invoice_date, due_date,
        payment_term_id, invoice_amount_ngn,
        credits_issued_ngn, payments_allocated_ngn,
        cash_refunded_ngn, outstanding_balance_ngn,
        CASE WHEN outstanding_balance_ngn < 0 THEN 0
             ELSE GREATEST(DATEDIFF(p_AsOfDate, due_date), 0)
        END AS days_past_due,
        CASE
            WHEN outstanding_balance_ngn < 0 THEN 'Customer Credit'
            WHEN DATEDIFF(p_AsOfDate, due_date) <= 0 THEN 'Not Overdue'
            WHEN DATEDIFF(p_AsOfDate, due_date) <= 30 THEN '1-30 Days'
            WHEN DATEDIFF(p_AsOfDate, due_date) <= 60 THEN '31-60 Days'
            WHEN DATEDIFF(p_AsOfDate, due_date) <= 90 THEN '61-90 Days'
            ELSE 'Over 90 Days'
        END AS ageing_bucket
    FROM balances
    WHERE outstanding_balance_ngn <> 0
    ORDER BY outstanding_balance_ngn DESC;
END //
DELIMITER ;

/* Procedure validation calls (run individually as needed):
   CALL usp_ReceivablesAging('2025-12-31', NULL);
   CALL usp_ReceivablesAging('2025-12-31', 'BR5');
   CALL usp_ReceivablesAging('2025-06-15', NULL);

   Negative-path tests should raise SQLSTATE 45000:
   CALL usp_ReceivablesAging(NULL, NULL);
   CALL usp_ReceivablesAging('2021-12-31', NULL);
   CALL usp_ReceivablesAging('2026-01-01', NULL);
   CALL usp_ReceivablesAging('2025-12-31', 'NOT_A_BRANCH');
*/



