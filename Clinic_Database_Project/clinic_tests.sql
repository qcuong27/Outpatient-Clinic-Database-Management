-- =====================================================================
-- OUTPATIENT CLINIC - AUTOMATED TEST SUITE (MySQL 8.0+)
-- Run AFTER clinic_db.sql:   mysql -u <admin> -p < clinic_tests.sql
--
-- * Every test runs inside a transaction that is ROLLED BACK, so the sample
--   data is never changed (a before/after checksum is compared at the end).
-- * Expected failures are trapped with a CONTINUE HANDLER (helper procedures
--   t_expect_error / t_expect_ok), so one failure never stops the suite.
-- * Results are collected in a MEMORY temporary table (it survives ROLLBACK)
--   and printed as one PASS/FAIL report.  Nothing is hard-coded as "PASS":
--   the status is computed by comparing the expected and the actual outcome.
-- * Concurrency and privilege tests cannot be expressed in one SQL session;
--   they are executed by clinic_python_tests.py (see README).
-- =====================================================================
USE clinic_db;

-- ---------------------------------------------------------------------
-- Test harness
-- ---------------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS t_results;
CREATE TEMPORARY TABLE t_results (
    seq        INT AUTO_INCREMENT PRIMARY KEY,
    test_id    VARCHAR(10),
    test_name  VARCHAR(70),
    objective  VARCHAR(200),
    expected   VARCHAR(200),
    actual     VARCHAR(250),
    status     VARCHAR(6)
) ENGINE = MEMORY;

DELIMITER $$
DROP PROCEDURE IF EXISTS t_record$$
CREATE PROCEDURE t_record(IN p_id VARCHAR(10), IN p_name VARCHAR(70), IN p_obj VARCHAR(200),
                          IN p_expected VARCHAR(200), IN p_actual VARCHAR(250), IN p_ok BOOLEAN)
BEGIN
    INSERT INTO t_results (test_id, test_name, objective, expected, actual, status)
    VALUES (p_id, p_name, p_obj, p_expected, p_actual, IF(p_ok, 'PASS', 'FAIL'));
END$$

-- expects the statement to fail with MySQL error number p_errno (and optional message fragment)
DROP PROCEDURE IF EXISTS t_expect_error$$
CREATE PROCEDURE t_expect_error(IN p_id VARCHAR(10), IN p_name VARCHAR(70), IN p_obj VARCHAR(200),
                                IN p_sql TEXT, IN p_errno INT, IN p_fragment VARCHAR(100))
BEGIN
    DECLARE v_errno INT DEFAULT 0;
    DECLARE v_msg   TEXT DEFAULT '';
    DECLARE v_e INT DEFAULT 0;
    DECLARE v_m TEXT DEFAULT '';
    -- GET DIAGNOSTICS must be the first statement of the handler; only the FIRST error is kept
    -- (a PREPARE failure must not be overwritten by the follow-up EXECUTE error)
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_e = MYSQL_ERRNO, v_m = MESSAGE_TEXT;
        IF v_errno = 0 THEN
            SET v_errno = v_e;
            SET v_msg = v_m;
        END IF;
    END;
    SET @t_sql = p_sql;
    PREPARE t_stmt FROM @t_sql;
    EXECUTE t_stmt;
    DEALLOCATE PREPARE t_stmt;
    CALL t_record(p_id, p_name, p_obj,
        CONCAT('error ', p_errno, IF(p_fragment IS NULL, '', CONCAT(' containing "', p_fragment, '"'))),
        CONCAT('error ', v_errno, ': ', LEFT(v_msg, 150)),
        v_errno = p_errno AND (p_fragment IS NULL OR LOCATE(p_fragment, v_msg) > 0));
END$$

-- expects the statement to succeed
DROP PROCEDURE IF EXISTS t_expect_ok$$
CREATE PROCEDURE t_expect_ok(IN p_id VARCHAR(10), IN p_name VARCHAR(70), IN p_obj VARCHAR(200),
                             IN p_sql TEXT)
BEGIN
    DECLARE v_errno INT DEFAULT 0;
    DECLARE v_msg   TEXT DEFAULT '';
    DECLARE v_e INT DEFAULT 0;
    DECLARE v_m TEXT DEFAULT '';
    -- GET DIAGNOSTICS must be the first statement of the handler; only the FIRST error is kept
    -- (a PREPARE failure must not be overwritten by the follow-up EXECUTE error)
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_e = MYSQL_ERRNO, v_m = MESSAGE_TEXT;
        IF v_errno = 0 THEN
            SET v_errno = v_e;
            SET v_msg = v_m;
        END IF;
    END;
    SET @t_sql = p_sql;
    PREPARE t_stmt FROM @t_sql;
    EXECUTE t_stmt;
    DEALLOCATE PREPARE t_stmt;
    CALL t_record(p_id, p_name, p_obj, 'statement succeeds',
        IF(v_errno = 0, 'statement succeeded', CONCAT('error ', v_errno, ': ', LEFT(v_msg, 150))),
        v_errno = 0);
END$$

-- compares an expected and an actual value (both passed as text)
DROP PROCEDURE IF EXISTS t_expect_value$$
CREATE PROCEDURE t_expect_value(IN p_id VARCHAR(10), IN p_name VARCHAR(70), IN p_obj VARCHAR(200),
                                IN p_expected VARCHAR(200), IN p_actual VARCHAR(250))
BEGIN
    CALL t_record(p_id, p_name, p_obj, p_expected, COALESCE(p_actual, 'NULL'),
                  p_actual IS NOT NULL AND p_actual = p_expected);
END$$
DELIMITER ;

-- ---------------------------------------------------------------------
-- Reference data (looked up, nothing hard-coded) and the "before" checksum
-- ---------------------------------------------------------------------
SET @a_sched  = (SELECT MIN(appointment_id) FROM appointment WHERE visit_status = 'Scheduled');
SET @a_cancel = (SELECT MIN(appointment_id) FROM appointment WHERE visit_status = 'Cancelled');
SET @a_noinv  = (SELECT MIN(a.appointment_id) FROM appointment a
                 WHERE a.visit_status = 'Completed'
                   AND NOT EXISTS (SELECT 1 FROM invoice i WHERE i.appointment_id = a.appointment_id));
SET @inv_unpaid = (SELECT MIN(invoice_id) FROM invoice WHERE payment_status = 'Unpaid');
SET @snap_before = MD5(CONCAT_WS('|',
    (SELECT COUNT(*) FROM patient), (SELECT COUNT(*) FROM doctor), (SELECT COUNT(*) FROM staff),
    (SELECT COUNT(*) FROM appointment), (SELECT COUNT(*) FROM treatment_service),
    (SELECT COUNT(*) FROM appointment_service), (SELECT COUNT(*) FROM invoice), (SELECT COUNT(*) FROM payment),
    (SELECT SUM(total_amount) FROM invoice), (SELECT SUM(amount) FROM payment),
    (SELECT SUM(total_price) FROM appointment_service), (SELECT SUM(unit_price) FROM treatment_service),
    (SELECT GROUP_CONCAT(payment_status ORDER BY invoice_id) FROM invoice)));

CALL t_expect_value('T00a', 'Sample data is consistent before testing',
    'All reconciliation checks return 0 violations', '0',
    CAST((SELECT SUM(violation_count) FROM v_integrity_checks) AS CHAR));

-- =====================================================================
-- BLOCK A - invoice lifecycle on one real completed visit without invoice
-- =====================================================================
START TRANSACTION;
SET @svc_a1 = (SELECT MIN(service_id) FROM appointment_service WHERE appointment_id = @a_noinv);
SET @exp_total = (SELECT SUM(total_price) FROM appointment_service WHERE appointment_id = @a_noinv);

CALL t_expect_ok('T01a', 'Valid invoice creation', 'sp_create_invoice succeeds for a completed visit with services',
    'CALL sp_create_invoice(@a_noinv, 5, @out_total)');
SET @inv = (SELECT invoice_id FROM invoice WHERE appointment_id = @a_noinv);
CALL t_expect_value('T01b', 'Valid invoice: returned total', 'OUT parameter equals the sum of the service charges',
    CAST(@exp_total AS CHAR), CAST(@out_total AS CHAR));
CALL t_expect_value('T01c', 'Valid invoice: stored total and status', 'Invoice row holds the same total and status Unpaid',
    CONCAT(@exp_total, '/Unpaid'),
    (SELECT CONCAT(total_amount, '/', payment_status) FROM invoice WHERE invoice_id = @inv));

CALL t_expect_error('T02', 'Duplicate invoice creation', 'A second invoice for the same appointment is rejected',
    'CALL sp_create_invoice(@a_noinv, 5, @out_total2)', 1062, 'uq_invoice_appointment');

-- partial payment (about half of the total, rounded to 10,000)
SET @p1 = FLOOR(@exp_total / 2 / 10000) * 10000;
SET @p2 = @exp_total - @p1;
CALL t_expect_ok('T06a', 'Partial payment', 'sp_add_payment records a partial payment',
    'CALL sp_add_payment(@inv, @p1, ''cash'', 3, ''Deposit'', CURRENT_DATE, @st)');
CALL t_expect_value('T06b', 'Partial payment: status', 'Invoice becomes Partially Paid', 'Partially Paid',
    (SELECT payment_status FROM invoice WHERE invoice_id = @inv));

CALL t_expect_error('T10', 'INSERT overpayment', 'Payment larger than the outstanding balance is rejected',
    'INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (@inv, CURRENT_DATE, @p2 + 1, ''cash'')',
    1644, 'exceeds the outstanding balance');
CALL t_expect_error('T12a', 'Zero payment', 'A payment of 0 is rejected (CHECK constraint)',
    'INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (@inv, CURRENT_DATE, 0, ''cash'')',
    3819, 'chk_payment_amount');
CALL t_expect_error('T12b', 'Negative payment', 'A negative payment is rejected (CHECK constraint)',
    'INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (@inv, CURRENT_DATE, -5000, ''cash'')',
    3819, 'chk_payment_amount');
CALL t_expect_error('T32', 'Payment dated before invoice', 'A payment cannot precede the invoice issue date',
    'INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (@inv, DATE_SUB(CURRENT_DATE, INTERVAL 1 DAY), 1000, ''cash'')',
    1644, 'earlier than the invoice issue date');
CALL t_expect_error('T31', 'Invalid payment method', 'Only cash / card / transfer are accepted',
    'INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (@inv, CURRENT_DATE, 1000, ''cheque'')',
    3819, 'chk_payment_method');

CALL t_expect_error('T13', 'Payment transferred between invoices', 'Moving a payment to another invoice is rejected',
    'UPDATE payment SET invoice_id = @inv_unpaid WHERE invoice_id = @inv', 1644, 'cannot be moved to another invoice');

CALL t_expect_ok('T07a', 'Full payment', 'The remaining balance can be paid exactly',
    'CALL sp_add_payment(@inv, @p2, ''card'', 4, ''Final settlement'', CURRENT_DATE, @st2)');
CALL t_expect_value('T07b', 'Full payment: status', 'Invoice becomes Paid', 'Paid',
    (SELECT payment_status FROM invoice WHERE invoice_id = @inv));
CALL t_expect_error('T10b', 'Payment on a settled invoice', 'Any further payment is rejected once the balance is 0',
    'INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (@inv, CURRENT_DATE, 1, ''cash'')',
    1644, 'exceeds the outstanding balance');

SET @pay2 = (SELECT MAX(payment_id) FROM payment WHERE invoice_id = @inv);
CALL t_expect_error('T11', 'UPDATE overpayment', 'Increasing an existing payment above the total is rejected',
    'UPDATE payment SET amount = amount + 1 WHERE payment_id = @pay2', 1644, 'would exceed the invoice total');
CALL t_expect_ok('T09a', 'Payment amount modification', 'Decreasing a payment is allowed',
    'UPDATE payment SET amount = amount - 10000 WHERE payment_id = @pay2');
CALL t_expect_value('T09b', 'Payment modification: status', 'Paid -> Partially Paid after reducing a payment', 'Partially Paid',
    (SELECT payment_status FROM invoice WHERE invoice_id = @inv));
CALL t_expect_ok('T09c', 'Payment amount restored', 'Increasing back to the exact balance is allowed',
    'UPDATE payment SET amount = amount + 10000 WHERE payment_id = @pay2');
CALL t_expect_value('T09d', 'Payment modification: status', 'Partially Paid -> Paid after restoring the payment', 'Paid',
    (SELECT payment_status FROM invoice WHERE invoice_id = @inv));

-- invoice protection: cannot fall below the amount already paid
CALL t_expect_error('T19a', 'Reduction below paid amount (delete)', 'Deleting a service that would push the total below the paid amount is rejected',
    'DELETE FROM appointment_service WHERE appointment_id = @a_noinv AND service_id = @svc_a1', 1644, 'below the amount already paid');
CALL t_expect_error('T29a', 'Manual payment_status edit', 'payment_status cannot be edited by hand',
    'UPDATE invoice SET payment_status = ''Unpaid'' WHERE invoice_id = @inv', 1644, 'payment_status is derived');
CALL t_expect_error('T29b', 'Manual total_amount edit', 'total_amount cannot be edited by hand',
    'UPDATE invoice SET total_amount = 1 WHERE invoice_id = @inv', 1644, 'total_amount is derived');
CALL t_expect_error('T26', 'Cancel an invoiced appointment', 'An invoiced appointment cannot be cancelled',
    'UPDATE appointment SET visit_status = ''Cancelled'' WHERE appointment_id = @a_noinv', 1644, 'invoiced appointment cannot be cancelled');
CALL t_expect_error('T34', 'Move a service to another appointment', 'appointment_id of a prescribed service is immutable',
    'UPDATE appointment_service SET appointment_id = @a_sched WHERE appointment_id = @a_noinv AND service_id = @svc_a1', 1644, 'cannot be moved to another appointment');

-- quantity modification (invoice is Paid: total grows, status falls back to Partially Paid)
SET @price_a1 = (SELECT unit_price_at_visit FROM appointment_service WHERE appointment_id = @a_noinv AND service_id = @svc_a1);
CALL t_expect_ok('T14a', 'Service quantity modification', 'Increasing a quantity is allowed',
    'UPDATE appointment_service SET quantity = quantity + 1 WHERE appointment_id = @a_noinv AND service_id = @svc_a1');
CALL t_expect_value('T14b', 'Quantity modification: invoice total', 'Invoice total grows by one unit of the historical price',
    CAST(CAST(@exp_total + @price_a1 AS DECIMAL(14,2)) AS CHAR), (SELECT CAST(total_amount AS CHAR) FROM invoice WHERE invoice_id = @inv));
CALL t_expect_value('T14c', 'Quantity modification: status', 'Paid invoice with a new balance becomes Partially Paid', 'Partially Paid',
    (SELECT payment_status FROM invoice WHERE invoice_id = @inv));

-- service insertion: uses the CURRENT catalogue price and ignores a client-supplied price
SET @svc_new = (SELECT MIN(service_id) FROM treatment_service WHERE service_id NOT IN
                (SELECT service_id FROM appointment_service WHERE appointment_id = @a_noinv));
SET @price_new = (SELECT unit_price FROM treatment_service WHERE service_id = @svc_new);
SET @total_before_ins = (SELECT total_amount FROM invoice WHERE invoice_id = @inv);
CALL t_expect_ok('T15a', 'Service insertion', 'A service can be added to an invoiced visit (price supplied by the client is ignored)',
    'INSERT INTO appointment_service (appointment_id, service_id, quantity, unit_price_at_visit) VALUES (@a_noinv, @svc_new, 2, 1)');
CALL t_expect_value('T15b', 'Service insertion: historical price captured', 'unit_price_at_visit equals the current catalogue price',
    CAST(@price_new AS CHAR),
    (SELECT CAST(unit_price_at_visit AS CHAR) FROM appointment_service WHERE appointment_id = @a_noinv AND service_id = @svc_new));
CALL t_expect_value('T15c', 'Service insertion: invoice total', 'Invoice total grows by quantity x price',
    CAST(CAST(@total_before_ins + 2 * @price_new AS DECIMAL(14,2)) AS CHAR), (SELECT CAST(total_amount AS CHAR) FROM invoice WHERE invoice_id = @inv));
CALL t_expect_error('T29c', 'Direct total_price edit', 'total_price is a generated column and cannot be written',
    'UPDATE appointment_service SET total_price = 1 WHERE appointment_id = @a_noinv AND service_id = @svc_new', 3105, 'generated column');
CALL t_expect_error('T29d', 'Historical price edit', 'unit_price_at_visit cannot be changed after prescription',
    'UPDATE appointment_service SET unit_price_at_visit = 1 WHERE appointment_id = @a_noinv AND service_id = @svc_new', 1644, 'historical unit price cannot be modified');

-- service id modification: re-priced with the new service's current price
SET @svc_other = (SELECT MIN(service_id) FROM treatment_service WHERE service_id NOT IN
                  (SELECT service_id FROM appointment_service WHERE appointment_id = @a_noinv));
SET @price_other = (SELECT unit_price FROM treatment_service WHERE service_id = @svc_other);
CALL t_expect_ok('T17a', 'Service ID modification', 'The service of a prescribed line can be replaced',
    'UPDATE appointment_service SET service_id = @svc_other WHERE appointment_id = @a_noinv AND service_id = @svc_new');
CALL t_expect_value('T17b', 'Service ID modification: pricing', 'unit_price_at_visit becomes the new service price',
    CAST(@price_other AS CHAR),
    (SELECT CAST(unit_price_at_visit AS CHAR) FROM appointment_service WHERE appointment_id = @a_noinv AND service_id = @svc_other));
CALL t_expect_value('T17c', 'Service ID modification: invoice total', 'Invoice total reflects the replacement',
    CAST(CAST(@exp_total + @price_a1 + 2 * @price_other AS DECIMAL(14,2)) AS CHAR),
    (SELECT CAST(total_amount AS CHAR) FROM invoice WHERE invoice_id = @inv));

-- service deletion
CALL t_expect_ok('T16a', 'Service deletion', 'The added service can be deleted while the paid amount is still covered',
    'DELETE FROM appointment_service WHERE appointment_id = @a_noinv AND service_id = @svc_other');
CALL t_expect_value('T16b', 'Service deletion: invoice total', 'Invoice total decreases accordingly',
    CAST(CAST(@exp_total + @price_a1 AS DECIMAL(14,2)) AS CHAR), (SELECT CAST(total_amount AS CHAR) FROM invoice WHERE invoice_id = @inv));

-- payment deletion: status recalculated
SET @pay1 = (SELECT MIN(payment_id) FROM payment WHERE invoice_id = @inv);
CALL t_expect_ok('T08a', 'Payment deletion (last payment)', 'A payment can be deleted', 'DELETE FROM payment WHERE payment_id = @pay2');
CALL t_expect_value('T08b', 'Payment deletion: status', 'Invoice stays Partially Paid with one payment left', 'Partially Paid',
    (SELECT payment_status FROM invoice WHERE invoice_id = @inv));
CALL t_expect_ok('T08c', 'Payment deletion (all payments)', 'The remaining payment can be deleted', 'DELETE FROM payment WHERE payment_id = @pay1');
CALL t_expect_value('T08d', 'Payment deletion: status', 'Invoice returns to Unpaid when no payment remains', 'Unpaid',
    (SELECT payment_status FROM invoice WHERE invoice_id = @inv));
CALL t_expect_value('T08e', 'Reconciliation after invoice lifecycle', 'No integrity violation after the whole lifecycle', '0',
    CAST((SELECT SUM(violation_count) FROM v_integrity_checks) AS CHAR));
ROLLBACK;

-- =====================================================================
-- BLOCK B - invoice rules on invalid appointments and direct SQL access
-- =====================================================================
START TRANSACTION;
CALL t_expect_ok('T03a', 'Prescribe a service on a scheduled visit', 'Services may be prescribed for a Scheduled appointment',
    'INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (@a_sched, 1, 1)');
CALL t_expect_error('T03b', 'Invoice for a Scheduled appointment', 'Rejected: only Completed visits can be invoiced',
    'CALL sp_create_invoice(@a_sched, 5, @o)', 1644, 'Only completed appointments can be invoiced');
CALL t_expect_error('T04', 'Invoice for a Cancelled appointment', 'Rejected: only Completed visits can be invoiced',
    'CALL sp_create_invoice(@a_cancel, 5, @o)', 1644, 'Only completed appointments can be invoiced');
CALL t_expect_error('T33', 'Prescribe on a cancelled visit', 'Services cannot be added to a Cancelled appointment',
    'INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (@a_cancel, 1, 1)', 1644, 'cancelled appointment');
CALL t_expect_error('T25a', 'Direct invoice on a Scheduled visit', 'Direct INSERT is also rejected (rules do not depend on the procedure)',
    'INSERT INTO invoice (appointment_id, total_amount, payment_status) VALUES (@a_sched, 1, ''Paid'')', 1644, 'Only completed appointments');
CALL t_expect_error('T25b', 'Invoice for a non-existing appointment', 'Rejected with a meaningful message',
    'INSERT INTO invoice (appointment_id) VALUES (999999)', 1644, 'existing appointment');

-- completed visit without any service
INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, diagnosis, visit_status)
VALUES (1, 1, '2024-01-10', '10:00:00', 'Test visit without services', 'Completed');
SET @a_empty = LAST_INSERT_ID();
CALL t_expect_error('T05', 'Invoice without valid services', 'A completed visit without services cannot be invoiced',
    'CALL sp_create_invoice(@a_empty, 5, @o)', 1644, 'at least one billable service');

-- completed visit with exactly one service
INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, diagnosis, visit_status)
VALUES (2, 1, '2024-01-10', '11:00:00', 'Test visit with one service', 'Completed');
SET @a_one = LAST_INSERT_ID();
INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (@a_one, 1, 1);
CALL t_expect_ok('T25c', 'Direct invoice with forged derived values', 'INSERT is accepted but total_amount / payment_status are computed by the database',
    'INSERT INTO invoice (appointment_id, total_amount, payment_status) VALUES (@a_one, 1, ''Paid'')');
SET @inv_one = (SELECT invoice_id FROM invoice WHERE appointment_id = @a_one);
CALL t_expect_value('T25d', 'Forged values are overwritten', 'Stored total = service charge and status = Unpaid',
    CONCAT((SELECT CAST(total_price AS CHAR) FROM appointment_service WHERE appointment_id = @a_one), '/Unpaid'),
    (SELECT CONCAT(total_amount, '/', payment_status) FROM invoice WHERE invoice_id = @inv_one));
CALL t_expect_error('T16c', 'Delete the last service of an invoice', 'An invoice must keep at least one billable service',
    'DELETE FROM appointment_service WHERE appointment_id = @a_one', 1644, 'at least one billable service');
ROLLBACK;

-- =====================================================================
-- BLOCK C - historical pricing
-- =====================================================================
START TRANSACTION;
SET @svc_h = (SELECT service_id FROM v_service_usage ORDER BY times_prescribed DESC, service_id LIMIT 1);
SET @hist_before = (SELECT CONCAT(COUNT(*), '/', SUM(total_price)) FROM appointment_service WHERE service_id = @svc_h);
SET @inv_before  = (SELECT SUM(total_amount) FROM invoice);
SET @new_catalog = (SELECT unit_price + 50000 FROM treatment_service WHERE service_id = @svc_h);
CALL t_expect_ok('T18a', 'Catalogue price change', 'The list price of a service can be changed',
    'UPDATE treatment_service SET unit_price = unit_price + 50000 WHERE service_id = @svc_h');
CALL t_expect_value('T18b', 'Historical charges unchanged', 'Existing appointment_service lines keep their charges', @hist_before,
    (SELECT CONCAT(COUNT(*), '/', SUM(total_price)) FROM appointment_service WHERE service_id = @svc_h));
CALL t_expect_value('T18c', 'Historical invoices unchanged', 'The sum of all invoices does not move', CAST(@inv_before AS CHAR),
    (SELECT CAST(SUM(total_amount) AS CHAR) FROM invoice));
INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (@a_sched, @svc_h, 1);
CALL t_expect_value('T18d', 'New prescriptions use the new price', 'unit_price_at_visit = new catalogue price', CAST(@new_catalog AS CHAR),
    (SELECT CAST(unit_price_at_visit AS CHAR) FROM appointment_service WHERE appointment_id = @a_sched AND service_id = @svc_h));
CALL t_expect_value('T18e', 'Reconciliation after price change', 'No integrity violation', '0',
    CAST((SELECT SUM(violation_count) FROM v_integrity_checks) AS CHAR));
ROLLBACK;

-- =====================================================================
-- BLOCK D - scheduling, reporting scenarios in isolated months (2025)
-- =====================================================================
START TRANSACTION;
-- D1 doctor scheduling
SET @slot = (SELECT CONCAT(doctor_id, '|', appointment_date, '|', appointment_time) FROM appointment
             WHERE visit_status = 'Scheduled' ORDER BY appointment_id LIMIT 1);
SET @s_doc = (SELECT doctor_id FROM appointment WHERE appointment_id = @a_sched);
SET @s_date = (SELECT appointment_date FROM appointment WHERE appointment_id = @a_sched);
SET @s_time = (SELECT appointment_time FROM appointment WHERE appointment_id = @a_sched);
CALL t_expect_error('T20a', 'Duplicate doctor appointment', 'Same doctor, date and time as an active appointment is rejected',
    'INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time) VALUES (3, @s_doc, @s_date, @s_time)',
    1062, 'uq_doctor_active_slot');
SET @c_doc = (SELECT doctor_id FROM appointment WHERE appointment_id = @a_cancel);
SET @c_date = (SELECT appointment_date FROM appointment WHERE appointment_id = @a_cancel);
SET @c_time = (SELECT appointment_time FROM appointment WHERE appointment_id = @a_cancel);
CALL t_expect_ok('T20b', 'Re-use a cancelled slot', 'A cancelled appointment does not block the slot',
    'INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time) VALUES (3, @c_doc, @c_date, @c_time)');
CALL t_expect_error('T20c', 'Un-cancelling into a taken slot', 'Re-activating the cancelled visit now conflicts and is rejected',
    'UPDATE appointment SET visit_status = ''Scheduled'' WHERE appointment_id = @a_cancel', 1062, 'uq_doctor_active_slot');

-- D2 cross-month payments (Sept 2025 / Oct 2025: no sample data exists in these months)
INSERT INTO treatment_service (service_name, description, unit_price) VALUES ('TEST package 1,000,000', 'Test only', 1000000);
SET @svc_t = LAST_INSERT_ID();
INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, diagnosis, visit_status)
VALUES (1, 1, '2025-09-15', '09:00:00', 'Cross-month test', 'Completed');
SET @a_x = LAST_INSERT_ID();
INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (@a_x, @svc_t, 1);
INSERT INTO invoice (appointment_id, issue_date) VALUES (@a_x, '2025-09-20');
SET @inv_x = LAST_INSERT_ID();
INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (@inv_x, '2025-09-25', 400000, 'cash');
INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (@inv_x, '2025-10-05', 600000, 'transfer');
CALL t_expect_value('T21a', 'Cross-month: September cash flow', 'Invoiced 1,000,000 and only 400,000 received in September', '1/1000000.00/1/400000.00',
    (SELECT CONCAT(invoice_count, '/', total_invoice_amount, '/', payment_count, '/', total_paid) FROM v_revenue_by_month WHERE `year` = 2025 AND `month` = 9));
CALL t_expect_value('T21b', 'Cross-month: October cash flow', 'October has no invoice but 600,000 received (month included)', '0/0.00/1/600000.00',
    (SELECT CONCAT(invoice_count, '/', total_invoice_amount, '/', payment_count, '/', total_paid) FROM v_revenue_by_month WHERE `year` = 2025 AND `month` = 10));
CALL t_expect_value('T21c', 'Cross-month: September invoice cohort', 'The September invoices are fully collected to date (100%)', '1000000.00/0.00/100.00',
    (SELECT CONCAT(collected_to_date, '/', outstanding_to_date, '/', collection_rate_pct) FROM v_invoice_cohort_collection WHERE `year` = 2025 AND `month` = 9));
CALL t_expect_value('T21d', 'Cross-month: no duplication', 'One invoice with two payments is counted once', '1000000.00',
    (SELECT CAST(SUM(total_invoice_amount) AS CHAR) FROM v_revenue_by_month WHERE `year` = 2025));
CALL t_expect_value('T21e', 'Cross-month: invoice status', 'Invoice is Paid after both payments', 'Paid',
    (SELECT payment_status FROM invoice WHERE invoice_id = @inv_x));

-- D3 patients served: completed visits without invoice are counted, repeat visits do not inflate unique patients
INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, diagnosis, visit_status) VALUES
 (1, 1, '2025-03-05', '09:00:00', 'Visit 1', 'Completed'),
 (1, 2, '2025-03-06', '09:00:00', 'Visit 2 same patient', 'Completed'),
 (2, 1, '2025-03-07', '09:00:00', 'Visit 3', 'Completed');
INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, visit_status) VALUES
 (3, 1, '2025-03-08', '09:00:00', 'Cancelled'),
 (4, 1, '2025-03-09', '09:00:00', 'Scheduled');
CALL t_expect_value('T22a', 'Patients served: visits vs unique patients', '3 completed visits by 2 unique patients (no invoices exist)', '3/2',
    (SELECT CONCAT(completed_visits, '/', unique_patients_served) FROM v_patients_served_by_month WHERE `year` = 2025 AND `month` = 3));
CALL t_expect_value('T22b', 'Patients served: no invoices in that month', 'The month has no invoice at all', '0',
    CAST((SELECT COUNT(*) FROM v_revenue_by_month WHERE `year` = 2025 AND `month` = 3) AS CHAR));

-- D4 doctor without appointments
INSERT INTO doctor (full_name, specialization, phone_number, email, room_number)
VALUES ('Dr. Test Nobody', 'Neurology', '0999999999', 'test.nobody@clinic.vn', '999');
SET @d_new = LAST_INSERT_ID();
CALL t_expect_value('T23', 'Doctor without appointments', 'Workload row exists and every measure is 0 (never NULL)', '0/0/0/0/0/0.00',
    (SELECT CONCAT(total_appointments, '/', completed_appointments, '/', scheduled_appointments, '/', cancelled_appointments, '/',
                   distinct_patients_served, '/', invoiced_amount) FROM v_doctor_workload WHERE doctor_id = @d_new));

-- D5 service usage counts only completed visits
INSERT INTO treatment_service (service_name, description, unit_price) VALUES ('TEST usage service', 'Test only', 10000);
SET @svc_u = LAST_INSERT_ID();
INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, visit_status)
VALUES (5, 3, '2025-05-01', '09:00:00', 'Scheduled');
SET @a_u = LAST_INSERT_ID();
INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (@a_u, @svc_u, 2);
CALL t_expect_value('T24a', 'Scheduled service usage excluded', 'A service only prescribed on a Scheduled visit shows zeros', '0/0/0.00',
    (SELECT CONCAT(times_prescribed, '/', total_quantity, '/', charged_revenue) FROM v_service_usage WHERE service_id = @svc_u));
UPDATE appointment SET visit_status = 'Cancelled' WHERE appointment_id = @a_u;
CALL t_expect_value('T24b', 'Cancelled service usage excluded', 'After cancelling the visit the usage is still zero', '0/0/0.00',
    (SELECT CONCAT(times_prescribed, '/', total_quantity, '/', charged_revenue) FROM v_service_usage WHERE service_id = @svc_u));
UPDATE appointment SET visit_status = 'Completed', diagnosis = 'Test completed' WHERE appointment_id = @a_u;
CALL t_expect_value('T24c', 'Completed service usage counted', 'Once Completed the service is counted once with its historical price', '1/2/20000.00',
    (SELECT CONCAT(times_prescribed, '/', total_quantity, '/', charged_revenue) FROM v_service_usage WHERE service_id = @svc_u));
CALL t_expect_value('T24d', 'Never-used services stay visible', 'Every catalogue service appears in the view (22 sample + 2 test rows)',
    CAST((SELECT COUNT(*) FROM treatment_service) AS CHAR), CAST((SELECT COUNT(*) FROM v_service_usage) AS CHAR));
CALL t_expect_value('T24e', 'Usage revenue reconciles', 'Sum of usage revenue = charges of Completed visits',
    (SELECT CAST(SUM(aps.total_price) AS CHAR) FROM appointment_service aps JOIN appointment a ON a.appointment_id = aps.appointment_id WHERE a.visit_status = 'Completed'),
    (SELECT CAST(SUM(charged_revenue) AS CHAR) FROM v_service_usage));

-- D6 month without data
CALL t_expect_value('T27', 'Month without data', 'Views return no row (and no error) for a month without activity', '0/0/0',
    (SELECT CONCAT((SELECT COUNT(*) FROM v_revenue_by_month WHERE `year` = 2001), '/',
                   (SELECT COUNT(*) FROM v_patients_served_by_month WHERE `year` = 2001), '/',
                   (SELECT COUNT(*) FROM v_invoice_cohort_collection WHERE `year` = 2001))));
CALL t_expect_value('T97', 'Reconciliation at the end of the scenarios', 'Invoice totals, statuses and balances are consistent', '0',
    CAST((SELECT SUM(violation_count) FROM v_integrity_checks) AS CHAR));
ROLLBACK;

-- =====================================================================
-- BLOCK E - constraints and foreign keys
-- =====================================================================
START TRANSACTION;
CALL t_expect_error('T28a', 'FK: appointment -> patient', 'Unknown patient is rejected',
    'INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time) VALUES (999999, 1, ''2030-01-01'', ''08:00:00'')', 1452, 'fk_appointment_patient');
CALL t_expect_error('T28b', 'FK: appointment -> doctor', 'Unknown doctor is rejected',
    'INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time) VALUES (1, 999999, ''2030-01-01'', ''08:00:00'')', 1452, 'fk_appointment_doctor');
CALL t_expect_error('T28c', 'FK: appointment -> staff', 'Unknown staff member is rejected',
    'INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, booked_by) VALUES (1, 1, ''2030-01-01'', ''08:00:00'', 999999)', 1452, 'fk_appointment_staff');
CALL t_expect_error('T28d', 'FK: appointment_service -> service', 'Unknown service is rejected',
    'INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (@a_sched, 999999, 1)', 1452, 'fk_appsvc_service');
CALL t_expect_error('T28e', 'FK: payment -> invoice', 'Payment for an unknown invoice is rejected',
    'INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (999999, CURRENT_DATE, 1000, ''cash'')', 1644, 'existing invoice');
CALL t_expect_error('T28f', 'FK: delete a doctor with appointments', 'RESTRICT prevents deleting referenced rows',
    'DELETE FROM doctor WHERE doctor_id = 1', 1451, 'fk_appointment_doctor');
CALL t_expect_error('T28g', 'FK: delete an appointment with an invoice', 'An invoiced appointment cannot be deleted',
    'DELETE FROM appointment WHERE appointment_id = (SELECT MIN(appointment_id) FROM invoice)', 1451, 'fk_invoice_appointment');
CALL t_expect_error('T30a', 'Quantity 0', 'quantity must be positive', 'INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (@a_sched, 2, 0)', 3819, 'chk_appsvc_quantity');
CALL t_expect_error('T30b', 'Negative catalogue price', 'unit_price must be >= 0',
    'INSERT INTO treatment_service (service_name, unit_price) VALUES (''TEST negative'', -1)', 3819, 'chk_service_price');
CALL t_expect_error('T30c', 'Completed visit without diagnosis', 'Completed requires a diagnosis',
    'INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, visit_status) VALUES (1, 1, ''2030-02-01'', ''08:00:00'', ''Completed'')', 3819, 'chk_appointment_diagnosis');
CALL t_expect_error('T30d', 'Invalid visit status', 'Only Scheduled / Completed / Cancelled',
    'INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, visit_status) VALUES (1, 1, ''2030-02-01'', ''08:00:00'', ''Done'')', 3819, 'chk_appointment_status');
CALL t_expect_error('T35', 'Duplicate patient phone', 'UNIQUE(phone_number)',
    'INSERT INTO patient (full_name, date_of_birth, gender, phone_number) SELECT ''Dup'', ''1990-01-01'', ''Male'', phone_number FROM patient WHERE patient_id = 1', 1062, 'uq_patient_phone');
CALL t_expect_ok('T36a', 'Optional e-mail (first NULL)', 'A patient without e-mail is accepted',
    'INSERT INTO patient (full_name, date_of_birth, gender, phone_number) VALUES (''No Email 1'', ''1990-01-01'', ''Male'', ''0888000001'')');
CALL t_expect_ok('T36b', 'Optional e-mail (second NULL)', 'UNIQUE(email) allows several NULL values',
    'INSERT INTO patient (full_name, date_of_birth, gender, phone_number) VALUES (''No Email 2'', ''1990-01-01'', ''Female'', ''0888000002'')');
ROLLBACK;

-- ---------------------------------------------------------------------
-- Final checks and report
-- ---------------------------------------------------------------------
SET @snap_after = MD5(CONCAT_WS('|',
    (SELECT COUNT(*) FROM patient), (SELECT COUNT(*) FROM doctor), (SELECT COUNT(*) FROM staff),
    (SELECT COUNT(*) FROM appointment), (SELECT COUNT(*) FROM treatment_service),
    (SELECT COUNT(*) FROM appointment_service), (SELECT COUNT(*) FROM invoice), (SELECT COUNT(*) FROM payment),
    (SELECT SUM(total_amount) FROM invoice), (SELECT SUM(amount) FROM payment),
    (SELECT SUM(total_price) FROM appointment_service), (SELECT SUM(unit_price) FROM treatment_service),
    (SELECT GROUP_CONCAT(payment_status ORDER BY invoice_id) FROM invoice)));
CALL t_expect_value('T98', 'Sample data left untouched', 'Row counts, sums and statuses are identical before and after the suite', @snap_before, @snap_after);
CALL t_expect_value('T99', 'Final reconciliation', 'All reconciliation checks return 0 violations after the suite', '0',
    CAST((SELECT SUM(violation_count) FROM v_integrity_checks) AS CHAR));

SELECT test_id, test_name, status, expected, actual FROM t_results ORDER BY seq;
SELECT status, COUNT(*) AS tests FROM t_results GROUP BY status ORDER BY status;

DROP PROCEDURE IF EXISTS t_expect_value;
DROP PROCEDURE IF EXISTS t_expect_ok;
DROP PROCEDURE IF EXISTS t_expect_error;
DROP PROCEDURE IF EXISTS t_record;
