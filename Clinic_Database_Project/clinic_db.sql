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
-- =====================================================================
-- PART 2/6 : SAMPLE DATA  (15+ patients, 5+ doctors, 30+ appointments, 20+ services,
--              40+ appointment_service, 25+ invoices, 40+ payments, 5+ staff)
-- Inserted BEFORE the triggers are created so that the loaded values are kept exactly
-- as written. total_price is a generated column; unit_price_at_visit holds the price
-- charged at the time of each visit (services 4, 7 and 18 were repriced on 2026-11-27).
-- =====================================================================
USE clinic_db;

INSERT INTO staff (staff_id, full_name, position, phone_number, email) VALUES
    (1, 'Nguyen Thi Lan', 'Receptionist', '0901000001', 'lan.nguyen@clinic.vn'),
    (2, 'Tran Van Hung', 'Receptionist', '0901000002', 'hung.tran@clinic.vn'),
    (3, 'Le Thi Mai', 'Cashier', '0901000003', 'mai.le@clinic.vn'),
    (4, 'Pham Quoc Bao', 'Cashier', '0901000004', 'bao.pham@clinic.vn'),
    (5, 'Hoang Thi Thu', 'Billing Accountant', '0901000005', 'thu.hoang@clinic.vn'),
    (6, 'Dang Minh Tuan', 'Scheduling Coordinator', '0901000006', 'tuan.dang@clinic.vn');

INSERT INTO doctor (doctor_id, full_name, specialization, phone_number, email, room_number) VALUES
    (1, 'Dr. Nguyen Van Minh', 'General Medicine', '0912000001', 'minh.nguyen@clinic.vn', '101'),
    (2, 'Dr. Tran Thi Hoa', 'Cardiology', '0912000002', 'hoa.tran@clinic.vn', '102'),
    (3, 'Dr. Le Quang Huy', 'Pediatrics', '0912000003', 'huy.le@clinic.vn', '103'),
    (4, 'Dr. Pham Thi Ngoc', 'Dermatology', '0912000004', 'ngoc.pham@clinic.vn', '104'),
    (5, 'Dr. Vu Duc Thang', 'Ear Nose Throat (ENT)', '0912000005', 'thang.vu@clinic.vn', '105'),
    (6, 'Dr. Bui Thi Thanh', 'Obstetrics and Gynecology', '0912000006', 'thanh.bui@clinic.vn', '106');

INSERT INTO patient (patient_id, full_name, date_of_birth, gender, phone_number, email, address) VALUES
    (1, 'Nguyen Van An', '1985-03-12', 'Male', '0930001111', 'patient01@mail.com', '31 Xuan Thuy, Hanoi'),
    (2, 'Tran Thi Binh', '1990-07-25', 'Female', '0930002222', 'patient02@mail.com', '129 Tran Dai Nghia, Hanoi'),
    (3, 'Le Van Cuong', '1978-11-02', 'Male', '0930003333', 'patient03@mail.com', '58 Cau Giay, Hanoi'),
    (4, 'Pham Thi Dung', '1995-01-18', 'Female', '0930004444', 'patient04@mail.com', '147 Lang Ha, Hanoi'),
    (5, 'Hoang Van Em', '2015-05-30', 'Male', '0930005555', NULL, '193 Lang Ha, Hanoi'),
    (6, 'Vu Thi Phuong', '1988-09-09', 'Female', '0930006666', 'patient06@mail.com', '62 Giai Phong, Hanoi'),
    (7, 'Dang Van Giang', '1969-12-21', 'Male', '0930007777', 'patient07@mail.com', '158 Tran Dai Nghia, Hanoi'),
    (8, 'Bui Thi Hanh', '2018-02-14', 'Female', '0930008888', NULL, '29 Nguyen Trai, Hanoi'),
    (9, 'Do Van Hai', '1992-06-06', 'Male', '0930009999', 'patient09@mail.com', '26 Lang Ha, Hanoi'),
    (10, 'Ngo Thi Kim', '1983-04-27', 'Female', '0930011110', 'patient10@mail.com', '3 Lang Ha, Hanoi'),
    (11, 'Duong Van Long', '1975-08-15', 'Male', '0930012221', 'patient11@mail.com', '174 Xuan Thuy, Hanoi'),
    (12, 'Ly Thi Minh', '1999-10-10', 'Female', '0930013332', 'patient12@mail.com', '54 Cau Giay, Hanoi'),
    (13, 'Trinh Van Nam', '2012-03-03', 'Male', '0930014443', NULL, '65 Xuan Thuy, Hanoi'),
    (14, 'Phan Thi Oanh', '1980-01-30', 'Female', '0930015554', 'patient14@mail.com', '92 Cau Giay, Hanoi'),
    (15, 'Vo Van Phuc', '1962-07-07', 'Male', '0930016665', 'patient15@mail.com', '191 Tran Dai Nghia, Hanoi'),
    (16, 'Dinh Thi Quyen', '1993-11-19', 'Female', '0930017776', 'patient16@mail.com', '186 Xuan Thuy, Hanoi'),
    (17, 'Mai Van Son', '1987-05-05', 'Male', '0930018887', 'patient17@mail.com', '23 Nguyen Trai, Hanoi'),
    (18, 'Chu Thi Thao', '1972-09-23', 'Female', '0930019998', 'patient18@mail.com', '74 Lang Ha, Hanoi');

INSERT INTO treatment_service (service_id, service_name, description, unit_price) VALUES
    (1, 'General Examination', 'Consultation with a general practitioner', 150000),
    (2, 'Cardiology Consultation', 'Specialist heart consultation', 300000),
    (3, 'Pediatric Consultation', 'Consultation for children under 16', 200000),
    (4, 'Dermatology Consultation', 'Skin, hair and nail consultation', 270000),
    (5, 'ENT Consultation', 'Ear, nose and throat consultation', 220000),
    (6, 'Gynecology Consultation', 'Women''s health consultation', 280000),
    (7, 'Complete Blood Count', 'Laboratory test CBC', 130000),
    (8, 'Blood Glucose Test', 'Fasting blood sugar test', 60000),
    (9, 'Lipid Panel', 'Cholesterol and triglycerides test', 180000),
    (10, 'Liver Function Test', 'AST, ALT, bilirubin test', 200000),
    (11, 'Urinalysis', 'Routine urine test', 80000),
    (12, 'Electrocardiogram (ECG)', '12-lead resting ECG', 150000),
    (13, 'Chest X-Ray', 'Digital chest radiography', 220000),
    (14, 'Abdominal Ultrasound', 'Ultrasound of abdominal organs', 250000),
    (15, 'Obstetric Ultrasound', 'Pregnancy ultrasound', 300000),
    (16, 'ENT Endoscopy', 'Nasal and throat endoscopy', 350000),
    (17, 'Allergy Skin Test', 'Skin prick allergy panel', 400000),
    (18, 'Antibiotic Course', 'Prescribed antibiotic pack', 190000),
    (19, 'Pain Relief Medication', 'Analgesic pack', 70000),
    (20, 'Antihistamine Medication', 'Anti-allergy pack', 90000),
    (21, 'Topical Skin Cream', 'Prescription cream', 130000),
    (22, 'Vitamin Supplement', 'Multivitamin course', 110000);

INSERT INTO appointment (appointment_id, patient_id, doctor_id, appointment_date, appointment_time, diagnosis, visit_status, booked_by) VALUES
    (1, 16, 6, '2026-06-01', '10:30:00', 'Cervicitis', 'Completed', 2),
    (2, 16, 6, '2026-06-05', '16:00:00', 'Cervicitis', 'Completed', 6),
    (3, 11, 4, '2026-06-12', '13:30:00', 'Atopic dermatitis', 'Completed', 2),
    (4, 17, 5, '2026-06-23', '10:00:00', 'Pharyngitis', 'Completed', 1),
    (5, 7, 4, '2026-07-03', '15:00:00', 'Fungal skin infection', 'Completed', 1),
    (6, 18, 5, '2026-07-14', '15:00:00', 'Chronic sinusitis', 'Completed', 6),
    (7, 10, 4, '2026-07-16', '14:30:00', 'Acne vulgaris', 'Completed', 2),
    (8, 10, 4, '2026-07-18', '08:30:00', 'Contact eczema', 'Completed', 2),
    (9, 14, 1, '2026-08-12', '13:30:00', NULL, 'Cancelled', 6),
    (10, 9, 5, '2026-08-17', '08:00:00', 'Deviated septum - mild', 'Completed', 2),
    (11, 2, 6, '2026-08-17', '08:30:00', 'Ovarian cyst - observation', 'Completed', 2),
    (12, 18, 2, '2026-08-19', '09:00:00', 'Stable angina follow-up', 'Completed', 2),
    (13, 7, 1, '2026-08-27', '16:00:00', 'Acute upper respiratory infection', 'Completed', 1),
    (14, 4, 4, '2026-08-28', '15:00:00', 'Fungal skin infection', 'Completed', 2),
    (15, 3, 1, '2026-09-08', '15:30:00', 'Gastritis', 'Completed', 2),
    (16, 18, 2, '2026-09-16', '14:00:00', 'Mild hypertension', 'Completed', 6),
    (17, 2, 6, '2026-09-16', '14:30:00', 'Routine prenatal check', 'Completed', 6),
    (18, 16, 2, '2026-09-21', '09:00:00', NULL, 'Cancelled', 1),
    (19, 10, 5, '2026-09-23', '13:30:00', 'Chronic sinusitis', 'Completed', 1),
    (20, 12, 4, '2026-09-23', '15:30:00', 'Contact eczema', 'Completed', 6),
    (21, 4, 5, '2026-10-09', '13:30:00', 'Chronic sinusitis', 'Completed', 6),
    (22, 12, 2, '2026-10-14', '10:00:00', 'Mild hypertension', 'Completed', 1),
    (23, 13, 3, '2026-10-22', '14:30:00', 'Allergic rhinitis', 'Completed', 2),
    (24, 14, 4, '2026-10-23', '13:30:00', 'Acne vulgaris', 'Completed', 6),
    (25, 3, 6, '2026-10-26', '14:30:00', 'Routine prenatal check', 'Completed', 2),
    (26, 7, 6, '2026-11-05', '15:00:00', 'Cervicitis', 'Completed', 2),
    (27, 13, 3, '2026-11-07', '16:00:00', 'Viral fever', 'Completed', 6),
    (28, 11, 1, '2026-11-09', '08:00:00', 'Type 2 diabetes follow-up', 'Completed', 1),
    (29, 11, 5, '2026-11-10', '10:00:00', NULL, 'Cancelled', 6),
    (30, 10, 4, '2026-11-16', '14:30:00', 'Contact eczema', 'Completed', 6),
    (31, 12, 4, '2026-11-17', '10:30:00', 'Acne vulgaris', 'Completed', 1),
    (32, 16, 4, '2026-11-30', '13:30:00', NULL, 'Scheduled', 6),
    (33, 16, 2, '2026-12-02', '14:30:00', NULL, 'Scheduled', 2),
    (34, 1, 2, '2026-12-04', '13:30:00', NULL, 'Scheduled', 1),
    (35, 18, 1, '2026-12-08', '13:30:00', NULL, 'Scheduled', 1),
    (36, 17, 1, '2026-12-15', '08:00:00', NULL, 'Scheduled', 6);

INSERT INTO appointment_service (appointment_id, service_id, quantity, unit_price_at_visit) VALUES
    (1, 6, 1, 280000),
    (1, 15, 1, 300000),
    (2, 6, 1, 280000),
    (2, 11, 1, 80000),
    (3, 4, 1, 250000),
    (3, 18, 1, 180000),
    (4, 5, 1, 220000),
    (4, 18, 1, 180000),
    (5, 4, 1, 250000),
    (5, 21, 2, 130000),
    (6, 5, 1, 220000),
    (6, 19, 2, 70000),
    (6, 20, 1, 90000),
    (7, 4, 1, 250000),
    (7, 20, 1, 90000),
    (7, 17, 1, 400000),
    (8, 4, 1, 250000),
    (8, 20, 2, 90000),
    (10, 5, 1, 220000),
    (10, 19, 2, 70000),
    (10, 18, 1, 180000),
    (11, 6, 1, 280000),
    (11, 22, 2, 110000),
    (11, 11, 1, 80000),
    (12, 2, 1, 300000),
    (12, 22, 1, 110000),
    (13, 1, 1, 150000),
    (13, 8, 1, 60000),
    (14, 4, 1, 250000),
    (14, 17, 1, 400000),
    (15, 1, 1, 150000),
    (15, 19, 1, 70000),
    (16, 2, 1, 300000),
    (16, 22, 1, 110000),
    (16, 9, 1, 180000),
    (17, 6, 1, 280000),
    (17, 14, 1, 250000),
    (17, 7, 1, 120000),
    (19, 5, 1, 220000),
    (19, 16, 1, 350000),
    (20, 4, 1, 250000),
    (20, 21, 1, 130000),
    (20, 20, 1, 90000),
    (21, 5, 1, 220000),
    (21, 16, 1, 350000),
    (22, 2, 1, 300000),
    (22, 12, 1, 150000),
    (22, 7, 1, 120000),
    (23, 3, 1, 200000),
    (23, 7, 1, 120000),
    (24, 4, 1, 250000),
    (24, 20, 1, 90000),
    (25, 6, 1, 280000),
    (25, 22, 1, 110000),
    (26, 6, 1, 280000),
    (26, 22, 1, 110000),
    (26, 15, 1, 300000),
    (27, 3, 1, 200000),
    (27, 11, 1, 80000),
    (27, 18, 1, 180000),
    (28, 1, 1, 150000),
    (28, 7, 1, 120000),
    (30, 4, 1, 250000),
    (30, 20, 1, 90000),
    (30, 21, 1, 130000),
    (31, 4, 1, 250000),
    (31, 21, 1, 130000);

INSERT INTO invoice (invoice_id, appointment_id, issue_date, total_amount, payment_status, issued_by) VALUES
    (1, 1, '2026-06-02', 580000, 'Paid', 5),
    (2, 2, '2026-06-06', 360000, 'Paid', 5),
    (3, 3, '2026-06-13', 430000, 'Paid', 5),
    (4, 4, '2026-06-23', 400000, 'Paid', 3),
    (5, 5, '2026-07-04', 510000, 'Paid', 3),
    (6, 6, '2026-07-15', 450000, 'Paid', 5),
    (7, 7, '2026-07-16', 740000, 'Paid', 5),
    (8, 8, '2026-07-19', 430000, 'Paid', 3),
    (9, 10, '2026-08-17', 540000, 'Paid', 3),
    (10, 11, '2026-08-17', 580000, 'Paid', 3),
    (11, 12, '2026-08-19', 410000, 'Paid', 5),
    (12, 13, '2026-08-28', 210000, 'Paid', 5),
    (13, 14, '2026-08-28', 650000, 'Paid', 5),
    (14, 15, '2026-09-08', 220000, 'Partially Paid', 5),
    (15, 16, '2026-09-17', 590000, 'Partially Paid', 5),
    (16, 17, '2026-09-17', 650000, 'Paid', 5),
    (17, 19, '2026-09-23', 570000, 'Partially Paid', 3),
    (18, 20, '2026-09-24', 470000, 'Partially Paid', 5),
    (19, 21, '2026-10-10', 570000, 'Partially Paid', 3),
    (20, 22, '2026-10-14', 570000, 'Partially Paid', 3),
    (21, 23, '2026-10-22', 320000, 'Partially Paid', 3),
    (22, 24, '2026-10-23', 340000, 'Unpaid', 5),
    (23, 25, '2026-10-26', 390000, 'Unpaid', 5),
    (24, 26, '2026-11-05', 690000, 'Unpaid', 3),
    (25, 27, '2026-11-07', 460000, 'Unpaid', 5);

INSERT INTO payment (payment_id, invoice_id, payment_date, amount, payment_method, remarks, received_by) VALUES
    (1, 1, '2026-06-02', 230000, 'card', 'Deposit', 4),
    (2, 1, '2026-06-09', 350000, 'cash', 'Final settlement', 4),
    (3, 2, '2026-06-06', 360000, 'cash', 'Full payment', 3),
    (4, 3, '2026-06-13', 350000, 'card', 'Deposit', 4),
    (5, 3, '2026-06-16', 10000, 'cash', 'Installment', 3),
    (6, 3, '2026-06-17', 70000, 'card', 'Final settlement', 4),
    (7, 4, '2026-06-23', 210000, 'cash', 'Deposit', 3),
    (8, 4, '2026-06-26', 190000, 'transfer', 'Final settlement', 3),
    (9, 5, '2026-07-04', 220000, 'transfer', 'Deposit', 4),
    (10, 5, '2026-07-05', 290000, 'transfer', 'Final settlement', 3),
    (11, 6, '2026-07-15', 450000, 'card', 'Full payment', 3),
    (12, 7, '2026-07-16', 470000, 'cash', 'Deposit', 4),
    (13, 7, '2026-07-22', 50000, 'cash', 'Installment', 4),
    (14, 7, '2026-07-28', 220000, 'card', 'Final settlement', 4),
    (15, 8, '2026-07-19', 380000, 'card', 'Deposit', 3),
    (16, 8, '2026-07-22', 50000, 'transfer', 'Final settlement', 4),
    (17, 9, '2026-08-17', 10000, 'card', 'Deposit', 4),
    (18, 9, '2026-08-18', 530000, 'transfer', 'Final settlement', 3),
    (19, 10, '2026-08-17', 580000, 'card', 'Full payment', 4),
    (20, 11, '2026-08-19', 20000, 'cash', 'Deposit', 4),
    (21, 11, '2026-08-20', 330000, 'card', 'Installment', 4),
    (22, 11, '2026-08-29', 60000, 'transfer', 'Final settlement', 3),
    (23, 12, '2026-08-28', 30000, 'cash', 'Deposit', 4),
    (24, 12, '2026-09-03', 180000, 'transfer', 'Final settlement', 4),
    (25, 13, '2026-08-28', 250000, 'cash', 'Deposit', 4),
    (26, 13, '2026-09-02', 400000, 'transfer', 'Final settlement', 4),
    (27, 14, '2026-09-08', 70000, 'transfer', 'Deposit', 3),
    (28, 14, '2026-09-16', 100000, 'card', 'Partial settlement - balance remaining', 4),
    (29, 15, '2026-09-17', 170000, 'card', 'Deposit', 3),
    (30, 15, '2026-09-20', 240000, 'cash', 'Partial settlement - balance remaining', 3),
    (31, 16, '2026-09-17', 90000, 'card', 'Deposit', 4),
    (32, 16, '2026-09-21', 390000, 'transfer', 'Installment', 3),
    (33, 16, '2026-09-25', 170000, 'cash', 'Final settlement', 3),
    (34, 17, '2026-09-23', 140000, 'cash', 'Deposit', 4),
    (35, 17, '2026-09-28', 110000, 'transfer', 'Partial settlement - balance remaining', 4),
    (36, 18, '2026-09-24', 150000, 'cash', 'Deposit', 3),
    (37, 18, '2026-09-30', 100000, 'transfer', 'Partial settlement - balance remaining', 4),
    (38, 19, '2026-10-10', 140000, 'cash', 'Deposit', 4),
    (39, 19, '2026-10-15', 110000, 'card', 'Partial settlement - balance remaining', 3),
    (40, 20, '2026-10-14', 170000, 'card', 'Deposit', 4),
    (41, 20, '2026-10-21', 160000, 'card', 'Partial settlement - balance remaining', 3),
    (42, 21, '2026-10-22', 90000, 'card', 'Deposit', 4),
    (43, 21, '2026-10-29', 70000, 'transfer', 'Partial settlement - balance remaining', 4);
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
-- =====================================================================
-- PART 6/6 : ROLES AND PRIVILEGES  (DCL - least privilege)
-- Derived financial columns are protected twice: by triggers (any account)
-- and by column-level privileges (no role may UPDATE total_amount or
-- payment_status; triggers run with the privileges of their DEFINER).
-- Create real accounts separately, for example:
--   CREATE USER 'cashier_anna'@'localhost' IDENTIFIED BY '<choose-a-password>';
--   GRANT role_cashier TO 'cashier_anna'@'localhost';
--   SET DEFAULT ROLE role_cashier TO 'cashier_anna'@'localhost';
-- =====================================================================
USE clinic_db;

DROP ROLE IF EXISTS role_receptionist, role_doctor, role_billing, role_cashier, role_manager;
CREATE ROLE role_receptionist, role_doctor, role_billing, role_cashier, role_manager;

-- Reception: registers patients and manages the agenda
GRANT SELECT ON clinic_db.patient     TO role_receptionist;
GRANT INSERT, UPDATE (full_name, date_of_birth, gender, phone_number, email, address)
      ON clinic_db.patient            TO role_receptionist;
GRANT SELECT ON clinic_db.doctor      TO role_receptionist;
GRANT SELECT ON clinic_db.appointment TO role_receptionist;
GRANT INSERT, UPDATE (appointment_date, appointment_time, visit_status, booked_by)
      ON clinic_db.appointment        TO role_receptionist;
GRANT SELECT ON clinic_db.v_appointments_summary TO role_receptionist;

-- Doctor: diagnosis and prescribed services
GRANT SELECT ON clinic_db.patient           TO role_doctor;
GRANT SELECT ON clinic_db.appointment       TO role_doctor;
GRANT UPDATE (diagnosis, visit_status) ON clinic_db.appointment TO role_doctor;
GRANT SELECT ON clinic_db.treatment_service TO role_doctor;
GRANT SELECT, INSERT, DELETE ON clinic_db.appointment_service TO role_doctor;
GRANT UPDATE (quantity, service_id) ON clinic_db.appointment_service TO role_doctor;

-- Billing accountant: invoices are created only through the procedure
GRANT SELECT ON clinic_db.invoice                TO role_billing;
GRANT SELECT ON clinic_db.appointment_service    TO role_billing;
GRANT SELECT ON clinic_db.v_invoice_balance      TO role_billing;
GRANT EXECUTE ON PROCEDURE clinic_db.sp_create_invoice TO role_billing;

-- Cashier: records payments (validated by triggers); may correct remarks only
GRANT SELECT ON clinic_db.invoice            TO role_cashier;
GRANT SELECT, INSERT ON clinic_db.payment    TO role_cashier;
GRANT UPDATE (remarks) ON clinic_db.payment  TO role_cashier;
GRANT SELECT ON clinic_db.v_invoice_balance  TO role_cashier;
GRANT EXECUTE ON PROCEDURE clinic_db.sp_add_payment TO role_cashier;

-- Manager: read-only reporting
GRANT SELECT ON clinic_db.v_appointments_summary     TO role_manager;
GRANT SELECT ON clinic_db.v_doctor_workload          TO role_manager;
GRANT SELECT ON clinic_db.v_revenue_by_month         TO role_manager;
GRANT SELECT ON clinic_db.v_invoice_cohort_collection TO role_manager;
GRANT SELECT ON clinic_db.v_patients_served_by_month TO role_manager;
GRANT SELECT ON clinic_db.v_invoice_balance          TO role_manager;
GRANT SELECT ON clinic_db.v_service_usage            TO role_manager;
GRANT SELECT ON clinic_db.v_integrity_checks         TO role_manager;
GRANT EXECUTE ON PROCEDURE clinic_db.sp_monthly_revenue_report TO role_manager;
