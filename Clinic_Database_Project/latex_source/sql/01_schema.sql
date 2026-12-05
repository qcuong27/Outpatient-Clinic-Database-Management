-- =====================================================================
-- OUTPATIENT CLINIC MANAGEMENT SYSTEM
-- PART 1/6 : DATABASE AND TABLES            Target: MySQL 8.0+ (InnoDB)
-- Run this script with an administrative account (e.g. root).
-- WARNING: it DROPs and re-creates the database clinic_db.
-- =====================================================================
DROP DATABASE IF EXISTS clinic_db;
CREATE DATABASE clinic_db
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;
USE clinic_db;

-- ---------------------------------------------------------------------
-- 1. STAFF
-- ---------------------------------------------------------------------
CREATE TABLE staff (
    staff_id      INT AUTO_INCREMENT,
    full_name     VARCHAR(100) NOT NULL,
    position      VARCHAR(50)  NOT NULL,
    phone_number  VARCHAR(15)  NOT NULL,
    email         VARCHAR(100) NOT NULL,
    CONSTRAINT pk_staff       PRIMARY KEY (staff_id),
    CONSTRAINT uq_staff_phone UNIQUE (phone_number),
    CONSTRAINT uq_staff_email UNIQUE (email)
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- 2. PATIENT   (email is optional; UNIQUE allows several NULLs)
-- ---------------------------------------------------------------------
CREATE TABLE patient (
    patient_id     INT AUTO_INCREMENT,
    full_name      VARCHAR(100) NOT NULL,
    date_of_birth  DATE         NOT NULL,
    gender         VARCHAR(10)  NOT NULL,
    phone_number   VARCHAR(15)  NOT NULL,
    email          VARCHAR(100) NULL,
    address        VARCHAR(255) NULL,
    created_at     TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_patient         PRIMARY KEY (patient_id),
    CONSTRAINT uq_patient_phone   UNIQUE (phone_number),
    CONSTRAINT uq_patient_email   UNIQUE (email),
    CONSTRAINT chk_patient_gender CHECK (gender IN ('Male', 'Female', 'Other')),
    CONSTRAINT chk_patient_dob    CHECK (date_of_birth >= '1900-01-01')
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- 3. DOCTOR
-- ---------------------------------------------------------------------
CREATE TABLE doctor (
    doctor_id       INT AUTO_INCREMENT,
    full_name       VARCHAR(100) NOT NULL,
    specialization  VARCHAR(100) NOT NULL,
    phone_number    VARCHAR(15)  NOT NULL,
    email           VARCHAR(100) NOT NULL,
    room_number     VARCHAR(10)  NOT NULL,
    CONSTRAINT pk_doctor        PRIMARY KEY (doctor_id),
    CONSTRAINT uq_doctor_phone  UNIQUE (phone_number),
    CONSTRAINT uq_doctor_email  UNIQUE (email)
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- 4. TREATMENT_SERVICE  (catalogue; unit_price is the CURRENT list price)
-- ---------------------------------------------------------------------
CREATE TABLE treatment_service (
    service_id    INT AUTO_INCREMENT,
    service_name  VARCHAR(100)  NOT NULL,
    description   VARCHAR(255)  NULL,
    unit_price    DECIMAL(12,2) NOT NULL,
    CONSTRAINT pk_treatment_service  PRIMARY KEY (service_id),
    CONSTRAINT uq_service_name       UNIQUE (service_name),
    CONSTRAINT chk_service_price     CHECK (unit_price >= 0)
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- 5. APPOINTMENT
--    active_slot_doctor_id is a STORED generated column: it equals doctor_id
--    while the visit is not cancelled and NULL otherwise.  The UNIQUE index
--    on it makes "no double booking of a doctor" a declarative, race-free
--    rule (several NULLs are allowed, so cancelled visits never conflict).
--    MySQL forbids CASCADE / SET NULL actions on foreign keys whose column
--    feeds a stored generated column, hence doctor_id uses RESTRICT.
-- ---------------------------------------------------------------------
CREATE TABLE appointment (
    appointment_id    INT AUTO_INCREMENT,
    patient_id        INT          NOT NULL,
    doctor_id         INT          NOT NULL,
    appointment_date  DATE         NOT NULL,
    appointment_time  TIME         NOT NULL,
    diagnosis         VARCHAR(500) NULL,
    visit_status      VARCHAR(20)  NOT NULL DEFAULT 'Scheduled',
    booked_by         INT          NULL,
    active_slot_doctor_id INT GENERATED ALWAYS AS
        (CASE WHEN visit_status <> 'Cancelled' THEN doctor_id END) STORED,
    CONSTRAINT pk_appointment PRIMARY KEY (appointment_id),
    CONSTRAINT fk_appointment_patient FOREIGN KEY (patient_id)
        REFERENCES patient (patient_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_appointment_doctor  FOREIGN KEY (doctor_id)
        REFERENCES doctor (doctor_id)   ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_appointment_staff   FOREIGN KEY (booked_by)
        REFERENCES staff (staff_id)     ON DELETE SET NULL ON UPDATE CASCADE,
    CONSTRAINT uq_doctor_active_slot
        UNIQUE (active_slot_doctor_id, appointment_date, appointment_time),
    CONSTRAINT chk_appointment_status CHECK
        (visit_status IN ('Scheduled', 'Completed', 'Cancelled')),
    CONSTRAINT chk_appointment_diagnosis CHECK
        (visit_status <> 'Completed' OR diagnosis IS NOT NULL)
) ENGINE = InnoDB;

CREATE INDEX idx_appointment_patient ON appointment (patient_id);
CREATE INDEX idx_appointment_date    ON appointment (appointment_date);

-- ---------------------------------------------------------------------
-- 6. APPOINTMENT_SERVICE  (M:N link between visits and services)
--    unit_price_at_visit : price captured when the service is prescribed
--                          (historical; later catalogue changes do not
--                          affect it).  Set by a trigger, never by the user.
--    total_price         : generated = quantity * unit_price_at_visit
-- ---------------------------------------------------------------------
CREATE TABLE appointment_service (
    appointment_id       INT           NOT NULL,
    service_id           INT           NOT NULL,
    quantity             INT           NOT NULL DEFAULT 1,
    unit_price_at_visit  DECIMAL(12,2) NOT NULL DEFAULT 0,
    total_price          DECIMAL(12,2) GENERATED ALWAYS AS
                             (quantity * unit_price_at_visit) STORED NOT NULL,
    CONSTRAINT pk_appointment_service PRIMARY KEY (appointment_id, service_id),
    CONSTRAINT fk_appsvc_appointment FOREIGN KEY (appointment_id)
        REFERENCES appointment (appointment_id) ON DELETE CASCADE ON UPDATE CASCADE,
    CONSTRAINT fk_appsvc_service FOREIGN KEY (service_id)
        REFERENCES treatment_service (service_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT chk_appsvc_quantity CHECK (quantity > 0),
    CONSTRAINT chk_appsvc_price    CHECK (unit_price_at_visit >= 0)
) ENGINE = InnoDB;

CREATE INDEX idx_appsvc_service ON appointment_service (service_id);

-- ---------------------------------------------------------------------
-- 7. INVOICE  (at most one invoice per appointment)
--    total_amount and payment_status are derived values maintained by
--    triggers; a guard trigger rejects any manual value that disagrees.
-- ---------------------------------------------------------------------
CREATE TABLE invoice (
    invoice_id      INT AUTO_INCREMENT,
    appointment_id  INT           NOT NULL,
    issue_date      DATE          NOT NULL DEFAULT (CURRENT_DATE),
    total_amount    DECIMAL(12,2) NOT NULL DEFAULT 0,
    payment_status  VARCHAR(20)   NOT NULL DEFAULT 'Unpaid',
    issued_by       INT           NULL,
    CONSTRAINT pk_invoice PRIMARY KEY (invoice_id),
    CONSTRAINT uq_invoice_appointment UNIQUE (appointment_id),
    CONSTRAINT fk_invoice_appointment FOREIGN KEY (appointment_id)
        REFERENCES appointment (appointment_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_invoice_staff FOREIGN KEY (issued_by)
        REFERENCES staff (staff_id) ON DELETE SET NULL ON UPDATE CASCADE,
    CONSTRAINT chk_invoice_total  CHECK (total_amount >= 0),
    CONSTRAINT chk_invoice_status CHECK
        (payment_status IN ('Unpaid', 'Partially Paid', 'Paid'))
) ENGINE = InnoDB;

CREATE INDEX idx_invoice_issue_date ON invoice (issue_date);

-- ---------------------------------------------------------------------
-- 8. PAYMENT  (an invoice can be settled by several payments)
-- ---------------------------------------------------------------------
CREATE TABLE payment (
    payment_id      INT AUTO_INCREMENT,
    invoice_id      INT           NOT NULL,
    payment_date    DATE          NOT NULL DEFAULT (CURRENT_DATE),
    amount          DECIMAL(12,2) NOT NULL,
    payment_method  VARCHAR(10)   NOT NULL,
    remarks         VARCHAR(255)  NULL,
    received_by     INT           NULL,
    CONSTRAINT pk_payment PRIMARY KEY (payment_id),
    CONSTRAINT fk_payment_invoice FOREIGN KEY (invoice_id)
        REFERENCES invoice (invoice_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_payment_staff FOREIGN KEY (received_by)
        REFERENCES staff (staff_id) ON DELETE SET NULL ON UPDATE CASCADE,
    CONSTRAINT chk_payment_amount CHECK (amount > 0),
    CONSTRAINT chk_payment_method CHECK
        (payment_method IN ('cash', 'card', 'transfer'))
) ENGINE = InnoDB;

CREATE INDEX idx_payment_invoice ON payment (invoice_id);
CREATE INDEX idx_payment_date    ON payment (payment_date);
