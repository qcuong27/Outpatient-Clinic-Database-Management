-- =====================================================================
-- PART 5/6 : VIEWS
-- Every view joins several tables, aggregates, and pre-aggregates the
-- one-to-many side (payments / services) before joining so that no
-- invoice amount is ever counted twice.  All views are compatible with
-- ONLY_FULL_GROUP_BY.
-- =====================================================================
USE clinic_db;

-- V1 : one row per appointment with patient, doctor, billing state and service totals
CREATE OR REPLACE VIEW v_appointments_summary AS
SELECT  a.appointment_id,
        p.full_name                         AS patient_name,
        d.full_name                         AS doctor_name,
        d.specialization                    AS specialization,
        a.appointment_date,
        a.appointment_time,
        a.diagnosis,
        a.visit_status,
        COALESCE(s.service_count, 0)        AS service_count,
        COALESCE(s.services_cost, 0)        AS services_cost,
        COALESCE(i.payment_status, 'Not invoiced') AS billing_status
FROM appointment a
JOIN patient p ON p.patient_id = a.patient_id
JOIN doctor  d ON d.doctor_id  = a.doctor_id
LEFT JOIN (SELECT appointment_id,
                  COUNT(*)         AS service_count,
                  SUM(total_price) AS services_cost
           FROM appointment_service
           GROUP BY appointment_id) s ON s.appointment_id = a.appointment_id
LEFT JOIN invoice i ON i.appointment_id = a.appointment_id;

-- V2 : workload per doctor - doctors without appointments appear with zeros
CREATE OR REPLACE VIEW v_doctor_workload AS
SELECT  d.doctor_id,
        d.full_name                                   AS doctor_name,
        d.specialization,
        COUNT(a.appointment_id)                       AS total_appointments,
        CAST(COALESCE(SUM(CASE WHEN a.visit_status = 'Completed' THEN 1 ELSE 0 END), 0) AS SIGNED) AS completed_appointments,
        CAST(COALESCE(SUM(CASE WHEN a.visit_status = 'Scheduled' THEN 1 ELSE 0 END), 0) AS SIGNED) AS scheduled_appointments,
        CAST(COALESCE(SUM(CASE WHEN a.visit_status = 'Cancelled' THEN 1 ELSE 0 END), 0) AS SIGNED) AS cancelled_appointments,
        COUNT(DISTINCT CASE WHEN a.visit_status = 'Completed' THEN a.patient_id END) AS distinct_patients_served,
        COALESCE(SUM(i.total_amount), 0)              AS invoiced_amount
FROM doctor d
LEFT JOIN appointment a ON a.doctor_id = d.doctor_id
LEFT JOIN invoice i     ON i.appointment_id = a.appointment_id
GROUP BY d.doctor_id, d.full_name, d.specialization;

-- V3 : monthly cash flow.  INVOICED amounts are grouped by invoice issue date and
--      RECEIVED amounts by payment date; the two populations are not mixed.
--      Months that only contain payments (or only invoices) are included.
CREATE OR REPLACE VIEW v_revenue_by_month AS
SELECT  m.yr                                  AS `year`,
        m.mo                                  AS `month`,
        COALESCE(i.invoice_count, 0)          AS invoice_count,
        COALESCE(i.total_invoice_amount, 0)   AS total_invoice_amount,
        COALESCE(p.payment_count, 0)          AS payment_count,
        COALESCE(p.total_paid, 0)             AS total_paid
FROM (SELECT YEAR(issue_date) AS yr, MONTH(issue_date) AS mo FROM invoice
      UNION
      SELECT YEAR(payment_date), MONTH(payment_date) FROM payment) AS m
LEFT JOIN (SELECT YEAR(issue_date) AS yr, MONTH(issue_date) AS mo,
                  COUNT(*) AS invoice_count, SUM(total_amount) AS total_invoice_amount
           FROM invoice
           GROUP BY YEAR(issue_date), MONTH(issue_date)) AS i
       ON i.yr = m.yr AND i.mo = m.mo
LEFT JOIN (SELECT YEAR(payment_date) AS yr, MONTH(payment_date) AS mo,
                  COUNT(*) AS payment_count, SUM(amount) AS total_paid
           FROM payment
           GROUP BY YEAR(payment_date), MONTH(payment_date)) AS p
       ON p.yr = m.yr AND p.mo = m.mo;

-- V4 : collection performance of each invoice cohort (invoices grouped by issue month,
--      compared with ALL payments recorded so far against those same invoices)
CREATE OR REPLACE VIEW v_invoice_cohort_collection AS
SELECT  YEAR(i.issue_date)                              AS `year`,
        MONTH(i.issue_date)                             AS `month`,
        COUNT(*)                                        AS invoice_count,
        SUM(i.total_amount)                             AS total_invoice_amount,
        SUM(COALESCE(p.paid, 0))                        AS collected_to_date,
        SUM(i.total_amount - COALESCE(p.paid, 0))       AS outstanding_to_date,
        ROUND(100 * SUM(COALESCE(p.paid, 0)) / NULLIF(SUM(i.total_amount), 0), 2) AS collection_rate_pct
FROM invoice i
LEFT JOIN (SELECT invoice_id, SUM(amount) AS paid
           FROM payment GROUP BY invoice_id) p ON p.invoice_id = i.invoice_id
GROUP BY YEAR(i.issue_date), MONTH(i.issue_date);

-- V5 : completed visits and unique patients per month (by appointment date, not invoices)
CREATE OR REPLACE VIEW v_patients_served_by_month AS
SELECT  YEAR(a.appointment_date)    AS `year`,
        MONTH(a.appointment_date)   AS `month`,
        COUNT(*)                    AS completed_visits,
        COUNT(DISTINCT a.patient_id) AS unique_patients_served
FROM appointment a
WHERE a.visit_status = 'Completed'
GROUP BY YEAR(a.appointment_date), MONTH(a.appointment_date);

-- V6 : balance of every invoice
CREATE OR REPLACE VIEW v_invoice_balance AS
SELECT  i.invoice_id,
        p.full_name                                   AS patient_name,
        i.issue_date,
        i.total_amount,
        COALESCE(pay.paid, 0)                         AS paid_amount,
        i.total_amount - COALESCE(pay.paid, 0)        AS balance_due,
        COALESCE(pay.payment_count, 0)                AS payment_count,
        i.payment_status
FROM invoice i
JOIN appointment a ON a.appointment_id = i.appointment_id
JOIN patient p     ON p.patient_id = a.patient_id
LEFT JOIN (SELECT invoice_id, SUM(amount) AS paid, COUNT(*) AS payment_count
           FROM payment GROUP BY invoice_id) pay ON pay.invoice_id = i.invoice_id;

-- V7 : service usage - ONLY services of COMPLETED visits are counted; services that
--      were never used stay visible with zeros; revenue uses the historical price.
CREATE OR REPLACE VIEW v_service_usage AS
SELECT  s.service_id,
        s.service_name,
        s.unit_price                               AS current_unit_price,
        COALESCE(u.times_prescribed, 0)            AS times_prescribed,
        CAST(COALESCE(u.total_quantity, 0) AS SIGNED) AS total_quantity,
        COALESCE(u.charged_revenue, 0)             AS charged_revenue
FROM treatment_service s
LEFT JOIN (SELECT aps.service_id,
                  COUNT(*)              AS times_prescribed,
                  SUM(aps.quantity)     AS total_quantity,
                  SUM(aps.total_price)  AS charged_revenue
           FROM appointment_service aps
           JOIN appointment a ON a.appointment_id = aps.appointment_id
           WHERE a.visit_status = 'Completed'
           GROUP BY aps.service_id) u ON u.service_id = s.service_id;

-- V8 : data-integrity and financial reconciliation (every violation_count must be 0)
CREATE OR REPLACE VIEW v_integrity_checks AS
SELECT 'invoice total differs from service charges' AS check_name, COUNT(*) AS violation_count
FROM invoice i
WHERE i.total_amount <> (SELECT COALESCE(SUM(aps.total_price), 0)
                         FROM appointment_service aps WHERE aps.appointment_id = i.appointment_id)
UNION ALL
SELECT 'payment status differs from payments', COUNT(*)
FROM invoice i
LEFT JOIN (SELECT invoice_id, SUM(amount) AS paid FROM payment GROUP BY invoice_id) p
       ON p.invoice_id = i.invoice_id
WHERE i.payment_status <> CASE WHEN COALESCE(p.paid, 0) > 0 AND COALESCE(p.paid, 0) >= i.total_amount THEN 'Paid'
                               WHEN COALESCE(p.paid, 0) > 0 THEN 'Partially Paid'
                               ELSE 'Unpaid' END
UNION ALL
SELECT 'invoice paid above its total', COUNT(*)
FROM invoice i
JOIN (SELECT invoice_id, SUM(amount) AS paid FROM payment GROUP BY invoice_id) p
  ON p.invoice_id = i.invoice_id
WHERE p.paid > i.total_amount
UNION ALL
SELECT 'invoice on a non-completed appointment', COUNT(*)
FROM invoice i JOIN appointment a ON a.appointment_id = i.appointment_id
WHERE a.visit_status <> 'Completed'
UNION ALL
SELECT 'invoice without billable services', COUNT(*)
FROM invoice WHERE total_amount <= 0
UNION ALL
SELECT 'payment dated before its invoice', COUNT(*)
FROM payment pm JOIN invoice i ON i.invoice_id = pm.invoice_id
WHERE pm.payment_date < i.issue_date;
