-- =====================================================================
-- CAU LENH DE CHUP SCREENSHOT TRONG MYSQL WORKBENCH
-- Cach dung: 1) chay clinic_db.sql truoc (tia set).  2) mo file nay.
-- 3) dat con tro vao MOT cau lenh, bam Ctrl+Enter (chay cau hien tai).
-- 4) chup anh gom cau lenh o tren + Result Grid o duoi.
-- So "Figure N" trung voi so hinh trong bao cao.
-- Cac cau lenh o day KHONG sua du lieu.
-- =====================================================================
USE clinic_db;

-- Figure 3
SHOW FULL TABLES;

-- Figure 4
SELECT 'patient' AS table_name, COUNT(*) AS `rows` FROM patient
UNION ALL SELECT 'doctor', COUNT(*) FROM doctor
UNION ALL SELECT 'staff', COUNT(*) FROM staff
UNION ALL SELECT 'treatment_service', COUNT(*) FROM treatment_service
UNION ALL SELECT 'appointment', COUNT(*) FROM appointment
UNION ALL SELECT 'appointment_service', COUNT(*) FROM appointment_service
UNION ALL SELECT 'invoice', COUNT(*) FROM invoice
UNION ALL SELECT 'payment', COUNT(*) FROM payment;

-- Figure 5
SELECT 'appointments' AS entity, visit_status AS status, COUNT(*) AS n FROM appointment GROUP BY visit_status
UNION ALL SELECT 'invoices', payment_status, COUNT(*) FROM invoice GROUP BY payment_status;

-- Figure 6
DESCRIBE appointment;
-- Figure 7
DESCRIBE appointment_service;
-- Figure 8
DESCRIBE invoice;
-- Figure 9
DESCRIBE payment;

-- Figure 10
SELECT s.service_id, s.service_name, s.unit_price AS current_catalogue_price,
       aps.appointment_id, aps.unit_price_at_visit, aps.quantity, aps.total_price
FROM treatment_service s JOIN appointment_service aps ON aps.service_id = s.service_id
WHERE s.service_id IN (4, 7, 18) AND aps.unit_price_at_visit <> s.unit_price
ORDER BY s.service_id, aps.appointment_id LIMIT 12;

-- Figure 11
SELECT * FROM appointment_service LIMIT 14;

-- Figure 12
SELECT ROUTINE_NAME, ROUTINE_TYPE FROM information_schema.ROUTINES
WHERE ROUTINE_SCHEMA = 'clinic_db' ORDER BY ROUTINE_TYPE, ROUTINE_NAME;

-- Figure 13
SELECT TRIGGER_NAME, EVENT_MANIPULATION AS event, EVENT_OBJECT_TABLE AS on_table, ACTION_TIMING AS timing
FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA = 'clinic_db'
ORDER BY EVENT_OBJECT_TABLE, ACTION_TIMING, EVENT_MANIPULATION;

-- Figure 14
SHOW FULL TABLES WHERE Table_type = 'VIEW';

-- Figure 15
SELECT * FROM v_revenue_by_month ORDER BY `year`, `month`;
-- Figure 16
SELECT * FROM v_invoice_cohort_collection ORDER BY `year`, `month`;
-- Figure 17
SELECT * FROM v_patients_served_by_month ORDER BY `year`, `month`;
-- Figure 18
SELECT * FROM v_doctor_workload;
-- Figure 19
SELECT * FROM v_service_usage ORDER BY charged_revenue DESC LIMIT 10;
-- Figure 20
SELECT * FROM v_invoice_balance WHERE balance_due > 0 ORDER BY balance_due DESC LIMIT 12;
-- Figure 21
SELECT * FROM v_appointments_summary LIMIT 10;
-- Figure 22
SELECT * FROM v_integrity_checks;

-- Figure 23  (tra ve 2 tab ket qua: chup ca hai tab)
CALL sp_monthly_revenue_report(2026, 9);
-- Figure 24  (thang khong co du lieu)
CALL sp_monthly_revenue_report(2001, 1);

-- Figures 36-40: KHONG chup o day. Mo file clinic_tests.sql va chay ca file.
-- Figures 25-28, 41-42: chup terminal khi chay Python.
