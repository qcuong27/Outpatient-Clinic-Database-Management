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
