# Outpatient Clinic Management System – Database Final Project

A relational database (MySQL 8, InnoDB) for an outpatient clinic, with automatic invoice and payment logic,
reporting views, stored procedures, triggers, least-privilege roles and Python reporting/visualisation.

## 1. Business objectives
* Keep patient, doctor, appointment, billing and payment data accurate and consistent.
* Calculate invoice totals automatically from the services prescribed in a visit (using the price valid on the day of the visit).
* Keep each invoice's payment status (Unpaid / Partially Paid / Paid) up to date automatically.
* Report monthly invoiced amount, cash received, collection performance, patients served and doctor workload, and visualise them with Python.

## 2. Project structure
```
Clinic_Database_Project/
├── Clinic_Database_Project_Report.pdf           academic report built from the LaTeX source (88 pages)
├── Clinic_Database_Project_Report.docx          same report in Word format (alternative layout)
├── latex_source/            LaTeX source (NEU template), figures, SQL listings; compile with pdflatex main.tex
├── README.md  requirements.txt  .env.example  .gitignore
├── clinic_db.sql            complete database: schema, sample data, functions, procedures, triggers, views, roles
├── clinic_tests.sql         SQL test suite (93 tests, PASS/FAIL report, leaves the data unchanged)
├── clinic_report.py         Python reporting: queries, CSV files, charts
├── clinic_python_tests.py   Python tests: procedure results, concurrency, privileges (35 tests)
├── clinic_config.py         shared configuration / connection helper
├── report_output/charts/    7 charts (PNG)          report_output/csv/   11 CSV files
├── evidence/test_results/   raw outputs of the verification run (MySQL 8.0.46)
├── evidence/screenshots/    screenshots taken by the team (MySQL Workbench and terminal), original resolution
└── docs/                    ERD.png, CHANGELOG.md, ACADEMIC_REVIEW.md, SCREENSHOT_CHECKLIST.md
```

## 3. Requirements
* **MySQL 8.0 or newer** (needs CHECK constraints, generated columns, roles, expression defaults). Verified on **MySQL 8.0.46**; other versions were not tested.
* **Python 3.10+** (verified with Python 3.12.3) and the packages in `requirements.txt`.
* An administrative MySQL account (e.g. `root`) to create the database, routines and roles.

## 4. Database setup
`clinic_db.sql` is one script (6 parts in the right order). **It drops and re-creates the database `clinic_db`.**

* **Command line**
  ```bash
  mysql -u root -p < clinic_db.sql
  ```
* **MySQL Workbench:** File ▸ Open SQL Script ▸ `clinic_db.sql` ▸ run the whole script (lightning icon). `DELIMITER` lines are supported by the editor.

Execution order inside the file: 1 schema → 2 sample data → 3 functions and procedures → 4 triggers → 5 views → 6 roles.
Triggers are created after the data on purpose, so the loaded values are kept exactly as written.

Check the result:
```sql
USE clinic_db;
SELECT * FROM v_integrity_checks;   -- every violation_count must be 0
```

### Database users
The script creates **roles** only (`role_receptionist`, `role_doctor`, `role_billing`, `role_cashier`, `role_manager`), no passwords.
Create accounts with your own passwords, for example:
```sql
CREATE USER 'cashier_anna'@'localhost' IDENTIFIED BY '<choose-a-password>';
GRANT role_cashier TO 'cashier_anna'@'localhost';
SET DEFAULT ROLE role_cashier TO 'cashier_anna'@'localhost';
```
`clinic_report.py` needs an account with SELECT and EXECUTE privileges on `clinic_db` (it reads the views, the `payment` table and calls `sp_monthly_revenue_report`);
`clinic_python_tests.py` needs an administrative account because it creates a temporary database and users.

## 5. Python setup
```bash
python -m venv .venv
.venv\Scripts\activate          # Windows        (Linux/macOS: source .venv/bin/activate)
pip install -r requirements.txt
copy .env.example .env          # Linux/macOS: cp .env.example .env   -> then edit .env
```
`.env` (never commit it) holds `CLINIC_DB_HOST`, `CLINIC_DB_PORT`, `CLINIC_DB_USER`, `CLINIC_DB_PASSWORD`, `CLINIC_DB_NAME`
and optionally `CLINIC_DB_SOCKET`. No credential is stored in the source code. Test the connection:
```bash
python clinic_config.py
```

## 6. Running the reports
```bash
python clinic_report.py                         # month of the latest payment is used for the daily chart
python clinic_report.py --year 2026 --month 10  # explicit month for sp_monthly_revenue_report
python clinic_report.py --outdir my_output      # other output folder
```
Expected output (re-running overwrites the same names):
* `report_output/charts/` – `01_monthly_cash_flow.png`, `02_patients_served.png`, `03_doctor_workload.png`, `04_invoice_status.png`, `05_payment_methods.png`, `06_top_services.png`, `07_daily_cumulative_cash_flow.png`
* `report_output/csv/` – `monthly_cash_flow`, `invoice_cohort_collection`, `patients_served_by_month`, `doctor_workload`, `invoice_status`, `payment_methods`, `service_usage`, `kpi_selected_month`, `daily_cash_flow_selected_month`, `outstanding_invoices`, `integrity_checks`
Exit codes: 0 success, 1 reconciliation violation, 2 configuration or connection error.

## 7. Running the tests
```bash
# SQL suite (modifies nothing permanently: each scenario is rolled back)
mysql -u root -p -t < clinic_tests.sql
# Python tests: stored-procedure results, concurrency, privileges (builds and drops its own database clinic_db_pytest)
python clinic_python_tests.py
```
The SQL suite prints one PASS/FAIL row per test and a summary. `clinic_python_tests.py` needs the `mysql` server to accept
local connections for temporary users (`'pytest_*'@'localhost'`); it drops them at the end.
Recorded results: raw outputs of the verification run in `evidence/test_results/` and the team's own run in `evidence/screenshots/` (93/93 and 35/35 PASS on MySQL 8.0.46).

## 8. Key design decisions
* **KPI definitions:** *invoiced* = invoices by issue date; *cash received* = payments by payment date; *cohort collection* = payments against the invoices issued in a month; *patients served* = completed appointments by appointment date. Charged service revenue is not profit.
* **Historical pricing:** `appointment_service.unit_price_at_visit` is captured by a trigger; `total_price` is a generated column.
* **Rules for every modification path:** triggers, constraints and generated columns enforce the rules; procedures are thin wrappers.
* **Concurrency:** invoice rows are locked (`SELECT … FOR UPDATE`) in the triggers; double booking and duplicate invoices are blocked by UNIQUE indexes.

## 9. Troubleshooting
| Symptom | Cause / fix |
|---|---|
| `Missing environment variable(s)` | Create `.env` from `.env.example` or export the variables. |
| `Cannot connect to MySQL …` | Server not running, wrong host/port/socket, or wrong credentials. |
| `RuntimeError: 'cryptography' package is required` | `pip install cryptography` (needed for MySQL 8 `caching_sha2_password`). |
| `ERROR 3105 … generated column` | Do not insert/update `total_price`; it is computed. |
| `ERROR 1644 (45000)` | A business rule rejected the statement; the message says which one. |
| `ERROR 1062 uq_doctor_active_slot` | The doctor already has an active appointment at that date and time. |
| `ERROR 1819` / password policy | Choose a stronger password for the MySQL users you create. |
| Workbench stops at `DELIMITER` | Run the whole file with *Execute script*, not a single statement. |
| Test user creation fails in `clinic_python_tests.py` | The account in `.env` needs CREATE USER, CREATE ROLE and GRANT OPTION (use an administrative account). |

## 10. Known limitations
* Synthetic sample data (18 patients, 36 appointments); findings in the report illustrate the analyses only.
* Verified on MySQL 8.0.46 only: a Linux verification environment and the team's Windows computer (Python 3.13). Other MySQL versions and macOS were not tested.
* No refunds/credit notes, due dates or cost data; concurrency was tested for five specific races, not for every interleaving.
* The doctor foreign key uses RESTRICT (MySQL forbids cascading actions on columns used by a stored generated column).
