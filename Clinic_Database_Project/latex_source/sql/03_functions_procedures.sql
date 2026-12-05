-- =====================================================================
-- PART 3/6 : STORED FUNCTIONS AND STORED PROCEDURES
-- =====================================================================
USE clinic_db;
DELIMITER $$

-- ---------------------------------------------------------------------
-- F1  fn_invoice_total : sum of the service charges of an appointment
--     (locking read: always sees the latest committed data)
-- ---------------------------------------------------------------------
DROP FUNCTION IF EXISTS fn_invoice_total$$
CREATE FUNCTION fn_invoice_total(p_appointment_id INT)
RETURNS DECIMAL(12,2)
READS SQL DATA
BEGIN
    DECLARE v_total DECIMAL(12,2);
    SELECT COALESCE(SUM(total_price), 0) INTO v_total
    FROM appointment_service
    WHERE appointment_id = p_appointment_id
    FOR SHARE;
    RETURN v_total;
END$$

-- F2  fn_invoice_paid : sum of all payments of an invoice
DROP FUNCTION IF EXISTS fn_invoice_paid$$
CREATE FUNCTION fn_invoice_paid(p_invoice_id INT)
RETURNS DECIMAL(12,2)
READS SQL DATA
BEGIN
    DECLARE v_paid DECIMAL(12,2);
    SELECT COALESCE(SUM(amount), 0) INTO v_paid
    FROM payment
    WHERE invoice_id = p_invoice_id
    FOR SHARE;
    RETURN v_paid;
END$$

-- F3  fn_payment_status : the single definition of the payment status rule
DROP FUNCTION IF EXISTS fn_payment_status$$
CREATE FUNCTION fn_payment_status(p_total DECIMAL(12,2), p_paid DECIMAL(12,2))
RETURNS VARCHAR(20)
DETERMINISTIC
BEGIN
    IF p_paid > 0 AND p_paid >= p_total THEN
        RETURN 'Paid';
    ELSEIF p_paid > 0 THEN
        RETURN 'Partially Paid';
    END IF;
    RETURN 'Unpaid';
END$$

-- ---------------------------------------------------------------------
-- P1  sp_refresh_invoice : recalculate total_amount and payment_status
--     (called by the AFTER triggers of appointment_service and payment)
-- ---------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_refresh_invoice$$
CREATE PROCEDURE sp_refresh_invoice(IN p_invoice_id INT)
BEGIN
    DECLARE v_app   INT;
    DECLARE v_total DECIMAL(12,2);
    DECLARE v_paid  DECIMAL(12,2);

    SELECT appointment_id INTO v_app
    FROM invoice WHERE invoice_id = p_invoice_id FOR UPDATE;

    IF v_app IS NOT NULL THEN
        SET v_total = fn_invoice_total(v_app);
        SET v_paid  = fn_invoice_paid(p_invoice_id);
        UPDATE invoice
        SET total_amount   = v_total,
            payment_status = fn_payment_status(v_total, v_paid)
        WHERE invoice_id = p_invoice_id;
    END IF;
END$$

-- ---------------------------------------------------------------------
-- P2  sp_create_invoice : creates the invoice of one appointment
--     All validation lives in the BEFORE INSERT trigger on invoice, so a
--     direct INSERT is exactly as safe as this procedure.  A single INSERT
--     (including its trigger work) is atomic in InnoDB, therefore no explicit
--     transaction is needed and the caller may wrap the call in its own.
-- ---------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_create_invoice$$
CREATE PROCEDURE sp_create_invoice(
    IN  p_appointment_id INT,
    IN  p_issued_by      INT,
    OUT p_total_amount   DECIMAL(12,2))
BEGIN
    INSERT INTO invoice (appointment_id, issue_date, issued_by)
    VALUES (p_appointment_id, CURRENT_DATE, p_issued_by);

    SELECT total_amount INTO p_total_amount
    FROM invoice WHERE invoice_id = LAST_INSERT_ID();
END$$

-- ---------------------------------------------------------------------
-- P3  sp_add_payment : records a payment and returns the new invoice status
--     (validation is done by the BEFORE INSERT trigger on payment)
-- ---------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_add_payment$$
CREATE PROCEDURE sp_add_payment(
    IN  p_invoice_id   INT,
    IN  p_amount       DECIMAL(12,2),
    IN  p_method       VARCHAR(10),
    IN  p_staff_id     INT,
    IN  p_remarks      VARCHAR(255),
    IN  p_payment_date DATE,                 -- NULL = today
    OUT p_new_status   VARCHAR(20))
BEGIN
    INSERT INTO payment (invoice_id, payment_date, amount, payment_method, remarks, received_by)
    VALUES (p_invoice_id, COALESCE(p_payment_date, CURRENT_DATE), p_amount, p_method,
            p_remarks, p_staff_id);

    SELECT payment_status INTO p_new_status
    FROM invoice WHERE invoice_id = p_invoice_id;
END$$

-- ---------------------------------------------------------------------
-- P4  sp_monthly_revenue_report(year, month)
--     Result set 1 : one KPI row (always returned, zeros for empty months)
--     Result set 2 : daily breakdown (only days with activity)
--
--     KPI definitions
--      total_invoiced_amount      invoices whose ISSUE DATE is in the month
--      total_payments_received    payments whose PAYMENT DATE is in the month
--                                 (cash receipts, any invoice)
--      cohort_paid_by_month_end   payments dated up to the last day of the
--                                 month, against the invoices issued in the month
--      cohort_outstanding_at_month_end = total_invoiced - cohort_paid_by_month_end
--      cohort_collection_rate_pct = cohort_paid_by_month_end / total_invoiced
--      cohort_paid_to_date        all recorded payments against that cohort
--      completed_visits / unique_patients_served : COMPLETED appointments by
--                                 appointment date (independent of invoices)
-- ---------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_monthly_revenue_report$$
CREATE PROCEDURE sp_monthly_revenue_report(IN p_year INT, IN p_month INT)
BEGIN
    DECLARE v_start        DATE;
    DECLARE v_end          DATE;          -- first day of the NEXT month
    DECLARE v_inv_count    INT;
    DECLARE v_invoiced     DECIMAL(14,2);
    DECLARE v_pay_count    INT;
    DECLARE v_received     DECIMAL(14,2);
    DECLARE v_cohort_end   DECIMAL(14,2);
    DECLARE v_cohort_all   DECIMAL(14,2);
    DECLARE v_visits       INT;
    DECLARE v_patients     INT;

    IF p_year IS NULL OR p_year < 2000 OR p_year > 2100 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Year must be between 2000 and 2100';
    END IF;
    IF p_month IS NULL OR p_month < 1 OR p_month > 12 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Month must be between 1 and 12';
    END IF;

    SET v_start = MAKEDATE(p_year, 1) + INTERVAL (p_month - 1) MONTH;
    SET v_end   = v_start + INTERVAL 1 MONTH;

    SELECT COUNT(*), COALESCE(SUM(total_amount), 0)
      INTO v_inv_count, v_invoiced
    FROM invoice
    WHERE issue_date >= v_start AND issue_date < v_end;

    SELECT COUNT(*), COALESCE(SUM(amount), 0)
      INTO v_pay_count, v_received
    FROM payment
    WHERE payment_date >= v_start AND payment_date < v_end;

    SELECT COALESCE(SUM(CASE WHEN pm.payment_date < v_end THEN pm.amount END), 0),
           COALESCE(SUM(pm.amount), 0)
      INTO v_cohort_end, v_cohort_all
    FROM invoice i
    JOIN payment pm ON pm.invoice_id = i.invoice_id
    WHERE i.issue_date >= v_start AND i.issue_date < v_end;

    SELECT COUNT(*), COUNT(DISTINCT patient_id)
      INTO v_visits, v_patients
    FROM appointment
    WHERE visit_status = 'Completed'
      AND appointment_date >= v_start AND appointment_date < v_end;

    -- Result set 1: KPI summary
    SELECT p_year                                   AS report_year,
           p_month                                  AS report_month,
           v_inv_count                              AS invoices_issued,
           v_invoiced                               AS total_invoiced_amount,
           v_pay_count                              AS payments_received_count,
           v_received                               AS total_payments_received,
           v_cohort_end                             AS cohort_paid_by_month_end,
           v_invoiced - v_cohort_end                AS cohort_outstanding_at_month_end,
           ROUND(100 * v_cohort_end / NULLIF(v_invoiced, 0), 2)
                                                    AS cohort_collection_rate_pct,
           v_cohort_all                             AS cohort_paid_to_date,
           v_visits                                 AS completed_visits,
           v_patients                               AS unique_patients_served;

    -- Result set 2: daily activity (invoices issued and cash received)
    SELECT x.day_date,
           SUM(x.invoiced) AS invoiced_amount,
           SUM(x.received) AS received_amount
    FROM (
        SELECT issue_date AS day_date, total_amount AS invoiced, 0 AS received
        FROM invoice
        WHERE issue_date >= v_start AND issue_date < v_end
        UNION ALL
        SELECT payment_date, 0, amount
        FROM payment
        WHERE payment_date >= v_start AND payment_date < v_end
    ) AS x
    GROUP BY x.day_date
    ORDER BY x.day_date;
END$$

DELIMITER ;
