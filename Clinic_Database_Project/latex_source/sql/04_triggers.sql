-- =====================================================================
-- PART 4/6 : TRIGGERS
-- Business rules enforced for ALL data-modification paths (procedures,
-- direct SQL, applications).  Locking order used everywhere to avoid
-- deadlocks and races: appointment row -> invoice row -> child rows.
-- =====================================================================
USE clinic_db;
DELIMITER $$

-- =====================================================================
-- APPOINTMENT
-- =====================================================================
-- An invoiced visit must stay Completed and keep its patient.
DROP TRIGGER IF EXISTS trg_appointment_bu_billing_rules$$
CREATE TRIGGER trg_appointment_bu_billing_rules
BEFORE UPDATE ON appointment
FOR EACH ROW
BEGIN
    DECLARE v_invoice INT;

    SELECT invoice_id INTO v_invoice
    FROM invoice WHERE appointment_id = OLD.appointment_id FOR SHARE;

    IF v_invoice IS NOT NULL THEN
        IF NEW.visit_status <> 'Completed' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
                'An invoiced appointment cannot be cancelled or reopened';
        END IF;
        IF NEW.patient_id <> OLD.patient_id THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
                'The patient of an invoiced appointment cannot be changed';
        END IF;
    END IF;
END$$

-- =====================================================================
-- APPOINTMENT_SERVICE   (historical price + invoice protection)
-- =====================================================================
DROP TRIGGER IF EXISTS trg_appsvc_bi_price$$
CREATE TRIGGER trg_appsvc_bi_price
BEFORE INSERT ON appointment_service
FOR EACH ROW
BEGIN
    DECLARE v_status  VARCHAR(20);
    DECLARE v_price   DECIMAL(12,2);
    DECLARE v_invoice INT;

    SELECT visit_status INTO v_status
    FROM appointment WHERE appointment_id = NEW.appointment_id FOR SHARE;
    IF v_status = 'Cancelled' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'Services cannot be prescribed for a cancelled appointment';
    END IF;

    -- capture the current catalogue price; a client-supplied value is ignored
    SELECT unit_price INTO v_price
    FROM treatment_service WHERE service_id = NEW.service_id;
    SET NEW.unit_price_at_visit = COALESCE(v_price, 0);   -- unknown service: FK rejects the row

    -- serialize with other changes of the same invoice
    SELECT invoice_id INTO v_invoice
    FROM invoice WHERE appointment_id = NEW.appointment_id FOR UPDATE;
END$$

DROP TRIGGER IF EXISTS trg_appsvc_bu_rules$$
CREATE TRIGGER trg_appsvc_bu_rules
BEFORE UPDATE ON appointment_service
FOR EACH ROW
BEGIN
    DECLARE v_price   DECIMAL(12,2);
    DECLARE v_invoice INT;
    DECLARE v_total   DECIMAL(12,2);
    DECLARE v_paid    DECIMAL(12,2);

    IF NEW.appointment_id <> OLD.appointment_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'A prescribed service cannot be moved to another appointment';
    END IF;

    IF NEW.service_id <> OLD.service_id THEN
        SELECT unit_price INTO v_price
        FROM treatment_service WHERE service_id = NEW.service_id;
        IF v_price IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The new service does not exist';
        END IF;
        SET NEW.unit_price_at_visit = v_price;      -- new service: current catalogue price
    ELSEIF NEW.unit_price_at_visit <> OLD.unit_price_at_visit THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'The historical unit price cannot be modified';
    END IF;

    SELECT invoice_id INTO v_invoice
    FROM invoice WHERE appointment_id = OLD.appointment_id FOR UPDATE;
    IF v_invoice IS NOT NULL THEN
        SET v_total = fn_invoice_total(OLD.appointment_id) - OLD.total_price
                      + NEW.quantity * NEW.unit_price_at_visit;
        SET v_paid  = fn_invoice_paid(v_invoice);
        IF v_total <= 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
                'An invoice must keep at least one billable service';
        ELSEIF v_total < v_paid THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
                'Change rejected: the invoice total would fall below the amount already paid';
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS trg_appsvc_bd_rules$$
CREATE TRIGGER trg_appsvc_bd_rules
BEFORE DELETE ON appointment_service
FOR EACH ROW
BEGIN
    DECLARE v_invoice INT;
    DECLARE v_total   DECIMAL(12,2);
    DECLARE v_paid    DECIMAL(12,2);

    SELECT invoice_id INTO v_invoice
    FROM invoice WHERE appointment_id = OLD.appointment_id FOR UPDATE;
    IF v_invoice IS NOT NULL THEN
        SET v_total = fn_invoice_total(OLD.appointment_id) - OLD.total_price;
        SET v_paid  = fn_invoice_paid(v_invoice);
        IF v_total <= 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
                'An invoice must keep at least one billable service';
        ELSEIF v_total < v_paid THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
                'Deletion rejected: the invoice total would fall below the amount already paid';
        END IF;
    END IF;
END$$

DROP TRIGGER IF EXISTS trg_appsvc_ai_refresh$$
CREATE TRIGGER trg_appsvc_ai_refresh
AFTER INSERT ON appointment_service
FOR EACH ROW
BEGIN
    DECLARE v_invoice INT;
    SELECT invoice_id INTO v_invoice FROM invoice WHERE appointment_id = NEW.appointment_id;
    IF v_invoice IS NOT NULL THEN CALL sp_refresh_invoice(v_invoice); END IF;
END$$

DROP TRIGGER IF EXISTS trg_appsvc_au_refresh$$
CREATE TRIGGER trg_appsvc_au_refresh
AFTER UPDATE ON appointment_service
FOR EACH ROW
BEGIN
    DECLARE v_invoice INT;
    SELECT invoice_id INTO v_invoice FROM invoice WHERE appointment_id = NEW.appointment_id;
    IF v_invoice IS NOT NULL THEN CALL sp_refresh_invoice(v_invoice); END IF;
END$$

DROP TRIGGER IF EXISTS trg_appsvc_ad_refresh$$
CREATE TRIGGER trg_appsvc_ad_refresh
AFTER DELETE ON appointment_service
FOR EACH ROW
BEGIN
    DECLARE v_invoice INT;
    SELECT invoice_id INTO v_invoice FROM invoice WHERE appointment_id = OLD.appointment_id;
    IF v_invoice IS NOT NULL THEN CALL sp_refresh_invoice(v_invoice); END IF;
END$$

-- =====================================================================
-- INVOICE
-- =====================================================================
DROP TRIGGER IF EXISTS trg_invoice_bi_rules$$
CREATE TRIGGER trg_invoice_bi_rules
BEFORE INSERT ON invoice
FOR EACH ROW
BEGIN
    DECLARE v_status VARCHAR(20);
    DECLARE v_total  DECIMAL(12,2);

    SELECT visit_status INTO v_status
    FROM appointment WHERE appointment_id = NEW.appointment_id FOR SHARE;

    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'An invoice must reference an existing appointment';
    ELSEIF v_status <> 'Completed' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'Only completed appointments can be invoiced';
    END IF;

    SET v_total = fn_invoice_total(NEW.appointment_id);
    IF v_total <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'An invoice must contain at least one billable service';
    END IF;

    -- derived values are always computed by the database
    SET NEW.total_amount   = v_total;
    SET NEW.payment_status = 'Unpaid';
END$$

-- Guard: derived columns cannot be edited by hand; the link to the visit is fixed.
DROP TRIGGER IF EXISTS trg_invoice_bu_guard$$
CREATE TRIGGER trg_invoice_bu_guard
BEFORE UPDATE ON invoice
FOR EACH ROW
BEGIN
    DECLARE v_total DECIMAL(12,2);
    DECLARE v_paid  DECIMAL(12,2);

    IF NEW.appointment_id <> OLD.appointment_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'The appointment of an invoice cannot be changed';
    END IF;

    SET v_total = fn_invoice_total(OLD.appointment_id);
    SET v_paid  = fn_invoice_paid(OLD.invoice_id);
    IF NEW.total_amount <> v_total THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'total_amount is derived from the prescribed services and cannot be edited';
    END IF;
    IF NEW.payment_status <> fn_payment_status(v_total, v_paid) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'payment_status is derived from the payments and cannot be edited';
    END IF;
END$$

-- =====================================================================
-- PAYMENT
-- =====================================================================
DROP TRIGGER IF EXISTS trg_payment_bi_validate$$
CREATE TRIGGER trg_payment_bi_validate
BEFORE INSERT ON payment
FOR EACH ROW
BEGIN
    DECLARE v_total DECIMAL(12,2);
    DECLARE v_issue DATE;
    DECLARE v_paid  DECIMAL(12,2);

    -- lock the invoice: concurrent payments of one invoice are serialized
    SELECT total_amount, issue_date INTO v_total, v_issue
    FROM invoice WHERE invoice_id = NEW.invoice_id FOR UPDATE;

    IF v_total IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'A payment must reference an existing invoice';
    END IF;
    IF NEW.payment_date < v_issue THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'The payment date cannot be earlier than the invoice issue date';
    END IF;

    SET v_paid = fn_invoice_paid(NEW.invoice_id);
    IF NEW.amount > v_total - v_paid THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'Payment exceeds the outstanding balance of the invoice';
    END IF;
END$$

DROP TRIGGER IF EXISTS trg_payment_bu_validate$$
CREATE TRIGGER trg_payment_bu_validate
BEFORE UPDATE ON payment
FOR EACH ROW
BEGIN
    DECLARE v_total      DECIMAL(12,2);
    DECLARE v_issue      DATE;
    DECLARE v_paid_other DECIMAL(12,2);

    IF NEW.invoice_id <> OLD.invoice_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'A payment cannot be moved to another invoice; delete it and record it again';
    END IF;

    SELECT total_amount, issue_date INTO v_total, v_issue
    FROM invoice WHERE invoice_id = OLD.invoice_id FOR UPDATE;

    IF NEW.payment_date < v_issue THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'The payment date cannot be earlier than the invoice issue date';
    END IF;

    -- the payment being changed is excluded from the sum before the new amount is added
    SELECT COALESCE(SUM(amount), 0) INTO v_paid_other
    FROM payment
    WHERE invoice_id = OLD.invoice_id AND payment_id <> OLD.payment_id
    FOR SHARE;

    IF v_paid_other + NEW.amount > v_total THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
            'The modified payment would exceed the invoice total';
    END IF;
END$$

DROP TRIGGER IF EXISTS trg_payment_bd_lock$$
CREATE TRIGGER trg_payment_bd_lock
BEFORE DELETE ON payment
FOR EACH ROW
BEGIN
    DECLARE v_invoice INT;
    SELECT invoice_id INTO v_invoice FROM invoice WHERE invoice_id = OLD.invoice_id FOR UPDATE;
END$$

-- Required trigger of the assignment: after every payment change the paid total is
-- recalculated and payment_status becomes Paid / Partially Paid / Unpaid.
DROP TRIGGER IF EXISTS trg_payment_ai_status$$
CREATE TRIGGER trg_payment_ai_status
AFTER INSERT ON payment
FOR EACH ROW
BEGIN
    CALL sp_refresh_invoice(NEW.invoice_id);
END$$

DROP TRIGGER IF EXISTS trg_payment_au_status$$
CREATE TRIGGER trg_payment_au_status
AFTER UPDATE ON payment
FOR EACH ROW
BEGIN
    CALL sp_refresh_invoice(NEW.invoice_id);
END$$

DROP TRIGGER IF EXISTS trg_payment_ad_status$$
CREATE TRIGGER trg_payment_ad_status
AFTER DELETE ON payment
FOR EACH ROW
BEGIN
    CALL sp_refresh_invoice(OLD.invoice_id);
END$$

DELIMITER ;
