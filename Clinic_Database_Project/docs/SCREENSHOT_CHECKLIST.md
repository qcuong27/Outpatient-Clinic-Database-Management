# Screenshot checklist for MySQL Workbench

The images in `evidence/screenshots/` were taken by the team in MySQL Workbench (server 8.0.46) and in a terminal, following this list;
the raw text of the first verification run is in `evidence/test_results/`. Use this list again if you need to repeat the screenshots:
run these statements after executing `clinic_db.sql` and capture the Result Grid / Output pane (`docs/workbench_screenshots.sql` contains them).

| # | What to capture | Statement or command |
|---|---|---|
| 1 | Tables and views | `USE clinic_db; SHOW FULL TABLES;` |
| 2 | Row counts | `SELECT 'patient', COUNT(*) FROM patient UNION ALL SELECT 'doctor', COUNT(*) FROM doctor UNION ALL SELECT 'appointment', COUNT(*) FROM appointment UNION ALL SELECT 'treatment_service', COUNT(*) FROM treatment_service UNION ALL SELECT 'appointment_service', COUNT(*) FROM appointment_service UNION ALL SELECT 'invoice', COUNT(*) FROM invoice UNION ALL SELECT 'payment', COUNT(*) FROM payment UNION ALL SELECT 'staff', COUNT(*) FROM staff;` |
| 3 | Table structure | `DESCRIBE appointment; DESCRIBE appointment_service; DESCRIBE invoice; DESCRIBE payment;` |
| 4 | Historical prices | `SELECT s.service_name, s.unit_price, aps.unit_price_at_visit FROM treatment_service s JOIN appointment_service aps USING (service_id) WHERE s.unit_price <> aps.unit_price_at_visit LIMIT 10;` |
| 5 | Views | `SELECT * FROM v_revenue_by_month; SELECT * FROM v_invoice_cohort_collection; SELECT * FROM v_patients_served_by_month; SELECT * FROM v_doctor_workload; SELECT * FROM v_service_usage; SELECT * FROM v_integrity_checks;` |
| 6 | Stored procedures | `CALL sp_monthly_revenue_report(2026, 9);` and `CALL sp_create_invoice(28, 5, @t); SELECT @t;` (run `ROLLBACK`/reload afterwards if you do not want to keep the invoice) |
| 7 | Triggers | `SELECT TRIGGER_NAME, EVENT_MANIPULATION, EVENT_OBJECT_TABLE, ACTION_TIMING FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA = 'clinic_db';` |
| 8 | SQL test suite | Open `clinic_tests.sql`, execute the whole script, capture the last two result tabs. |
| 9 | Python execution | Terminal: `python clinic_report.py` and `python clinic_python_tests.py`. |
| 10 | Charts | The generated files in `report_output/charts/`. |
