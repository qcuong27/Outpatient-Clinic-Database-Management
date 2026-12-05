#!/usr/bin/env python3
"""
Python test runner for what a single SQL session cannot show:
  * stored-procedure result sets (cross-month KPIs, empty month, invalid input)
  * consistency between views and the stored procedure
  * CONCURRENCY (two real connections racing for the same invoice / slot / appointment)
  * PRIVILEGES (least-privilege roles: allowed and denied operations)

It builds a SEPARATE database called clinic_db_pytest from the project scripts, so
the real clinic_db is never touched, and drops it (and its temporary users) at the end.
Roles of the copy are prefixed pytest_ to avoid colliding with the real roles.

Usage:   python clinic_python_tests.py            (needs CLINIC_DB_* variables, an admin account)
Exit code 0 = all tests passed.
"""
import secrets
import sys
import threading
import time
from decimal import Decimal
from pathlib import Path

import pymysql

from clinic_config import BASE_DIR, ConfigError, connect, get_settings, run_sql_script

TEST_DB = "clinic_db_pytest"
RESULTS = []


def record(test_id, name, expected, actual, ok):
    RESULTS.append((test_id, name, "PASS" if ok else "FAIL", str(expected), str(actual)))


def errno_of(exc):
    return exc.args[0] if exc.args else None


def expect_error(test_id, name, conn, sql, params=None, errnos=(1644,), fragment=None):
    try:
        with conn.cursor() as cur:
            cur.execute(sql, params)
        record(test_id, name, f"error in {sorted(errnos)}", "statement succeeded", False)
    except pymysql.MySQLError as exc:
        msg = str(exc.args[1]) if len(exc.args) > 1 else str(exc)
        ok = errno_of(exc) in errnos and (fragment is None or fragment in msg)
        record(test_id, name, f"error in {sorted(errnos)}" + (f' containing "{fragment}"' if fragment else ""),
               f"error {errno_of(exc)}: {msg[:90]}", ok)


def expect_ok(test_id, name, conn, sql, params=None):
    try:
        with conn.cursor() as cur:
            cur.execute(sql, params)
        record(test_id, name, "statement succeeds", "statement succeeded", True)
    except pymysql.MySQLError as exc:
        record(test_id, name, "statement succeeds", f"error {errno_of(exc)}: {exc.args[1][:90]}", False)


def one(conn, sql, params=None):
    with conn.cursor() as cur:
        cur.execute(sql, params)
        return cur.fetchone()


def call_report(conn, year, month):
    with conn.cursor() as cur:
        cur.callproc("sp_monthly_revenue_report", (year, month))
        summary = cur.fetchall()
        cur.nextset()
        daily = cur.fetchall()
    return summary, daily


# ---------------------------------------------------------------------------
# build the isolated test database from the project scripts
# ---------------------------------------------------------------------------
def build_database(admin):
    script = (BASE_DIR / "clinic_db.sql").read_text(encoding="utf-8")
    script = script.replace("clinic_db", TEST_DB).replace("role_", "pytest_role_")
    run_sql_script(admin, script)


# ---------------------------------------------------------------------------
# P1 - stored procedure scenarios
# ---------------------------------------------------------------------------
def test_procedures(conn):
    with conn.cursor() as cur:
        cur.execute("INSERT INTO treatment_service (service_name, unit_price) VALUES ('PY package', 1000000)")
        svc = cur.lastrowid
        cur.execute("INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, diagnosis, visit_status)"
                    " VALUES (1, 1, '2025-09-15', '09:00:00', 'cross-month', 'Completed')")
        app = cur.lastrowid
        cur.execute("INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (%s, %s, 1)", (app, svc))
        cur.execute("INSERT INTO invoice (appointment_id, issue_date) VALUES (%s, '2025-09-20')", (app,))
        inv = cur.lastrowid
        cur.execute("INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (%s, '2025-09-25', 400000, 'cash')", (inv,))
        cur.execute("INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (%s, '2025-10-05', 600000, 'transfer')", (inv,))

    s, d = call_report(conn, 2025, 9)
    r = s[0]
    record("P01a", "Report Sept 2025: invoiced / received", "1000000 / 400000",
           f"{r['total_invoiced_amount']} / {r['total_payments_received']}",
           r["total_invoiced_amount"] == Decimal("1000000") and r["total_payments_received"] == Decimal("400000"))
    record("P01b", "Report Sept 2025: cohort at month end", "paid 400000, outstanding 600000, rate 40.00",
           f"{r['cohort_paid_by_month_end']}, {r['cohort_outstanding_at_month_end']}, {r['cohort_collection_rate_pct']}",
           r["cohort_paid_by_month_end"] == Decimal("400000") and r["cohort_outstanding_at_month_end"] == Decimal("600000")
           and r["cohort_collection_rate_pct"] == Decimal("40.00"))
    record("P01c", "Report Sept 2025: cohort to date", "1000000", r["cohort_paid_to_date"],
           r["cohort_paid_to_date"] == Decimal("1000000"))
    record("P01d", "Report Sept 2025: daily set", "2 days (issue 20th, payment 25th)",
           [(str(x["day_date"]), x["invoiced_amount"], x["received_amount"]) for x in d],
           len(d) == 2 and d[0]["invoiced_amount"] == 1000000 and d[1]["received_amount"] == 400000)
    s, d = call_report(conn, 2025, 10)
    r = s[0]
    record("P01e", "Report Oct 2025: payments only", "invoiced 0, received 600000, cohort rate NULL",
           f"{r['total_invoiced_amount']}, {r['total_payments_received']}, {r['cohort_collection_rate_pct']}",
           r["total_invoiced_amount"] == 0 and r["total_payments_received"] == Decimal("600000")
           and r["cohort_collection_rate_pct"] is None)
    s, d = call_report(conn, 2001, 1)
    r = s[0]
    zero_cols = ["invoices_issued", "total_invoiced_amount", "payments_received_count", "total_payments_received",
                 "cohort_paid_by_month_end", "cohort_outstanding_at_month_end", "cohort_paid_to_date",
                 "completed_visits", "unique_patients_served"]
    record("P02a", "Report for a month without data", "one KPI row of zeros, NULL rate, no daily rows",
           f"{len(s)} row, daily rows={len(d)}",
           len(s) == 1 and all(r[c] == 0 for c in zero_cols) and r["cohort_collection_rate_pct"] is None and len(d) == 0)
    for tid, y, m, label in (("P02b", 2025, 13, "month 13"), ("P02c", 2025, 0, "month 0"), ("P02d", 1999, 5, "year 1999")):
        try:
            call_report(conn, y, m)
            record(tid, f"Report with invalid input ({label})", "error 1644", "no error", False)
        except pymysql.MySQLError as exc:
            record(tid, f"Report with invalid input ({label})", "error 1644", f"error {errno_of(exc)}: {exc.args[1]}", errno_of(exc) == 1644)

    # consistency between the views and the stored procedure for every month with data
    with conn.cursor() as cur:
        cur.execute("SELECT `year` y, `month` m, total_invoice_amount ti, total_paid tp FROM v_revenue_by_month")
        months = cur.fetchall()
    bad = []
    for row in months:
        s, _ = call_report(conn, row["y"], row["m"])
        r = s[0]
        if r["total_invoiced_amount"] != row["ti"] or r["total_payments_received"] != row["tp"]:
            bad.append((row["y"], row["m"]))
        v = one(conn, "SELECT completed_visits cv, unique_patients_served up FROM v_patients_served_by_month WHERE `year`=%s AND `month`=%s", (row["y"], row["m"]))
        if v and (r["completed_visits"] != v["cv"] or r["unique_patients_served"] != v["up"]):
            bad.append(("patients", row["y"], row["m"]))
        c = one(conn, "SELECT collected_to_date c FROM v_invoice_cohort_collection WHERE `year`=%s AND `month`=%s", (row["y"], row["m"]))
        if c and r["cohort_paid_to_date"] != c["c"]:
            bad.append(("cohort", row["y"], row["m"]))
    record("P03", "Views and stored procedure agree", f"0 mismatching months out of {len(months)}", f"{len(bad)} mismatches {bad}", not bad)


# ---------------------------------------------------------------------------
# P2 - concurrency (real parallel connections)
# ---------------------------------------------------------------------------
def worker(results, key, barrier, delay, statements, hold=0.0):
    """Run `statements` in one transaction; keep the locks `hold` seconds before COMMIT."""
    conn = connect(TEST_DB, autocommit=False)
    try:
        barrier.wait()
        time.sleep(delay)
        with conn.cursor() as cur:
            for sql, params in statements:
                cur.execute(sql, params)
        time.sleep(hold)
        conn.commit()
        results[key] = ("ok", None)
    except pymysql.MySQLError as exc:
        conn.rollback()
        results[key] = ("error", (errno_of(exc), str(exc.args[1]) if len(exc.args) > 1 else str(exc)))
    finally:
        conn.close()


def race(statements_a, statements_b, hold=1.0):
    results, barrier = {}, threading.Barrier(2)
    ta = threading.Thread(target=worker, args=(results, "A", barrier, 0.0, statements_a, hold))
    tb = threading.Thread(target=worker, args=(results, "B", barrier, 0.3, statements_b, 0.0))
    ta.start(); tb.start(); ta.join(); tb.join()
    return results


def test_concurrency(conn):
    # --- C1 two cashiers pay the same invoice at the same moment (60% + 60% of the balance)
    with conn.cursor() as cur:
        cur.execute("CALL sp_create_invoice((SELECT MIN(a.appointment_id) FROM appointment a WHERE a.visit_status='Completed' "
                    "AND NOT EXISTS (SELECT 1 FROM invoice i WHERE i.appointment_id=a.appointment_id)), 5, @t)")
        cur.execute("SELECT MAX(invoice_id) AS i, MAX(total_amount) AS t FROM invoice WHERE payment_status='Unpaid' AND invoice_id=(SELECT MAX(invoice_id) FROM invoice)")
        row = cur.fetchone()
    inv, total = row["i"], row["t"]
    amount = (total * Decimal("0.6")).quantize(Decimal("1."))
    pay = ("INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (%s, CURRENT_DATE, %s, 'cash')", (inv, amount))
    res = race([pay], [pay])
    outcomes = sorted(v[0] for v in res.values())
    paid = one(conn, "SELECT COALESCE(SUM(amount),0) s FROM payment WHERE invoice_id=%s", (inv,))["s"]
    status = one(conn, "SELECT payment_status s FROM invoice WHERE invoice_id=%s", (inv,))["s"]
    record("C01", "Concurrent overpayment race (2 x 60% of an invoice)", "one commit, one rejection (1644), paid <= total",
           f"{outcomes}, errors={[v[1][0] for v in res.values() if v[0]=='error']}, paid={paid} of {total}, status={status}",
           outcomes == ["error", "ok"] and paid <= total and status == "Partially Paid"
           and [v[1][0] for v in res.values() if v[0] == "error"] == [1644])

    # --- C2 two receptionists book the same doctor slot
    slot = ("INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time) VALUES (3, 6, '2031-01-15', '08:00:00')", None)
    res = race([slot], [slot])
    n = one(conn, "SELECT COUNT(*) c FROM appointment WHERE doctor_id=6 AND appointment_date='2031-01-15' AND appointment_time='08:00:00'")["c"]
    record("C02", "Concurrent double booking of one doctor slot", "one booking, one rejection (1062), 1 row stored",
           f"{sorted(v[0] for v in res.values())}, rows={n}",
           sorted(v[0] for v in res.values()) == ["error", "ok"] and n == 1
           and [v[1][0] for v in res.values() if v[0] == "error"] == [1062])

    # --- C3 two billing users invoice the same appointment
    with conn.cursor() as cur:
        cur.execute("INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, diagnosis, visit_status) "
                    "VALUES (4, 2, '2025-02-01', '09:00:00', 'concurrency', 'Completed')")
        app = cur.lastrowid
        cur.execute("INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (%s, 1, 1)", (app,))
    inv_call = ("INSERT INTO invoice (appointment_id, issued_by) VALUES (%s, 5)", (app,))
    res = race([inv_call], [inv_call])
    n = one(conn, "SELECT COUNT(*) c FROM invoice WHERE appointment_id=%s", (app,))["c"]
    record("C03", "Concurrent invoice creation for one appointment", "one invoice, one rejection (1062)",
           f"{sorted(v[0] for v in res.values())}, invoices={n}",
           sorted(v[0] for v in res.values()) == ["error", "ok"] and n == 1
           and [v[1][0] for v in res.values() if v[0] == "error"] == [1062])

    # --- C4 invoicing races with cancelling the same appointment
    with conn.cursor() as cur:
        cur.execute("INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, diagnosis, visit_status) "
                    "VALUES (5, 3, '2025-02-02', '09:00:00', 'concurrency 2', 'Completed')")
        app2 = cur.lastrowid
        cur.execute("INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (%s, 3, 1)", (app2,))
    create = ("INSERT INTO invoice (appointment_id, issued_by) VALUES (%s, 5)", (app2,))
    cancel = ("UPDATE appointment SET visit_status='Cancelled' WHERE appointment_id=%s", (app2,))
    res = race([create], [cancel])
    st = one(conn, "SELECT visit_status s FROM appointment WHERE appointment_id=%s", (app2,))["s"]
    n = one(conn, "SELECT COUNT(*) c FROM invoice WHERE appointment_id=%s", (app2,))["c"]
    record("C04", "Invoice creation racing with cancellation", "never 'Cancelled + invoice': cancel rejected (1644), status Completed, 1 invoice",
           f"A={res['A'][0]}, B={res['B'][0]}{'/' + str(res['B'][1][0]) if res['B'][0]=='error' else ''}, status={st}, invoices={n}",
           res["A"][0] == "ok" and res["B"][0] == "error" and res["B"][1][0] == 1644 and st == "Completed" and n == 1)

    # --- C5 payment racing with deletion of a service (total must never drop below paid)
    with conn.cursor() as cur:
        cur.execute("INSERT INTO appointment (patient_id, doctor_id, appointment_date, appointment_time, diagnosis, visit_status) "
                    "VALUES (6, 4, '2025-02-03', '09:00:00', 'concurrency 3', 'Completed')")
        app3 = cur.lastrowid
        cur.execute("INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (%s, 1, 1), (%s, 7, 1)", (app3, app3))
        cur.execute("INSERT INTO invoice (appointment_id, issue_date) VALUES (%s, '2025-02-03')", (app3,))
        inv3 = cur.lastrowid
        cur.execute("SELECT total_amount t FROM invoice WHERE invoice_id=%s", (inv3,))
        t3 = cur.fetchone()["t"]
    pay_amt = t3 - Decimal("1")        # almost everything: deleting any service would drop the total below paid
    pay3 = ("INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (%s, '2025-02-03', %s, 'cash')", (inv3, pay_amt))
    delsvc = ("DELETE FROM appointment_service WHERE appointment_id=%s AND service_id=7", (app3,))
    res = race([pay3], [delsvc])
    chk = one(conn, "SELECT i.total_amount t, COALESCE(SUM(p.amount),0) p FROM invoice i LEFT JOIN payment p ON p.invoice_id=i.invoice_id WHERE i.invoice_id=%s GROUP BY i.total_amount", (inv3,))
    record("C05", "Payment racing with service deletion", "paid never exceeds the invoice total; service deletion rejected",
           f"A={res['A'][0]}, B={res['B'][0]}, total={chk['t']}, paid={chk['p']}",
           chk["p"] <= chk["t"] and res["A"][0] == "ok" and res["B"][0] == "error")

    bad = one(conn, "SELECT SUM(violation_count) s FROM v_integrity_checks")["s"]
    record("C06", "Reconciliation after all concurrency tests", "0 violations", bad, bad == 0)


# ---------------------------------------------------------------------------
# P3 - privileges (least privilege)
# ---------------------------------------------------------------------------
def test_privileges(admin):
    users = {}
    settings = get_settings()
    try:
        for role in ("receptionist", "doctor", "billing", "cashier", "manager"):
            name, pwd = f"pytest_{role}", secrets.token_urlsafe(18)
            with admin.cursor() as cur:
                cur.execute(f"DROP USER IF EXISTS '{name}'@'localhost'")
                cur.execute(f"CREATE USER '{name}'@'localhost' IDENTIFIED BY %s", (pwd,))
                cur.execute(f"GRANT pytest_role_{role} TO '{name}'@'localhost'")
                cur.execute(f"SET DEFAULT ROLE ALL TO '{name}'@'localhost'")
            users[role] = (name, pwd)

        def as_user(role):
            name, pwd = users[role]
            kw = dict(user=name, password=pwd, database=TEST_DB, charset="utf8mb4", autocommit=True,
                      cursorclass=pymysql.cursors.DictCursor)
            kw["unix_socket" if "unix_socket" in settings else "host"] = settings.get("unix_socket", settings.get("host"))
            if "unix_socket" not in settings:
                kw["port"] = settings["port"]
            if settings.get("host") in ("127.0.0.1", "localhost") and "unix_socket" not in settings:
                kw["host"] = "localhost" if False else settings["host"]
            return pymysql.connect(**kw)

        DENIED = (1142, 1143, 1044, 1370)
        with admin.cursor() as cur:
            cur.execute("SELECT MIN(a.appointment_id) a FROM appointment a WHERE a.visit_status='Completed' AND NOT EXISTS "
                        "(SELECT 1 FROM invoice i WHERE i.appointment_id=a.appointment_id)")
            free_app = cur.fetchone()["a"]
            cur.execute("SELECT MIN(invoice_id) i FROM invoice WHERE payment_status <> 'Paid'")
            open_inv = cur.fetchone()["i"]
            cur.execute("SELECT MIN(appointment_id) a FROM appointment WHERE visit_status='Scheduled'")
            sched = cur.fetchone()["a"]

        rec = as_user("receptionist")
        expect_ok("S01a", "Receptionist registers a patient", rec,
                  "INSERT INTO patient (full_name, date_of_birth, gender, phone_number) VALUES ('Priv Test', '1990-01-01', 'Male', '0777000001')")
        expect_error("S01b", "Receptionist cannot record payments", rec,
                     "INSERT INTO payment (invoice_id, payment_date, amount, payment_method) VALUES (%s, CURRENT_DATE, 1, 'cash')", (open_inv,), DENIED)
        expect_error("S01c", "Receptionist cannot write diagnoses", rec,
                     "UPDATE appointment SET diagnosis='x' WHERE appointment_id=%s", (sched,), DENIED)
        rec.close()

        doc = as_user("doctor")
        expect_ok("S02a", "Doctor prescribes a service (trigger runs with definer rights)", doc,
                  "INSERT INTO appointment_service (appointment_id, service_id, quantity) VALUES (%s, 2, 1)", (sched,))
        expect_ok("S02b", "Doctor writes a diagnosis", doc, "UPDATE appointment SET diagnosis='priv test' WHERE appointment_id=%s", (sched,))
        expect_error("S02c", "Doctor cannot touch invoices", doc, "UPDATE invoice SET issue_date=CURRENT_DATE WHERE invoice_id=%s", (open_inv,), DENIED)
        expect_error("S02d", "Doctor cannot read payments", doc, "SELECT * FROM payment LIMIT 1", None, DENIED)
        doc.close()

        bil = as_user("billing")
        expect_error("S03a", "Billing cannot INSERT into invoice directly", bil,
                     "INSERT INTO invoice (appointment_id) VALUES (%s)", (free_app,), DENIED)
        expect_ok("S03b", "Billing creates an invoice through sp_create_invoice", bil,
                  "CALL sp_create_invoice(%s, 5, @o)", (free_app,))
        expect_error("S03c", "Billing cannot edit total_amount", bil, "UPDATE invoice SET total_amount=1 WHERE appointment_id=%s", (free_app,), DENIED)
        bil.close()

        cas = as_user("cashier")
        expect_ok("S04a", "Cashier records a payment through sp_add_payment", cas,
                  "CALL sp_add_payment(%s, 1000, 'cash', 3, 'priv test', CURRENT_DATE, @s)", (open_inv,))
        expect_error("S04b", "Cashier cannot edit payment amounts", cas, "UPDATE payment SET amount=amount+1 WHERE invoice_id=%s", (open_inv,), DENIED)
        expect_ok("S04c", "Cashier may correct remarks", cas, "UPDATE payment SET remarks='corrected' WHERE invoice_id=%s", (open_inv,))
        expect_error("S04d", "Cashier cannot edit payment_status", cas, "UPDATE invoice SET payment_status='Paid' WHERE invoice_id=%s", (open_inv,), DENIED)
        expect_error("S04e", "Cashier cannot create invoices", cas, "CALL sp_create_invoice(%s, 3, @o)", (free_app,), DENIED)
        cas.close()

        mgr = as_user("manager")
        expect_ok("S05a", "Manager reads a reporting view", mgr, "SELECT * FROM v_revenue_by_month")
        expect_ok("S05b", "Manager runs the monthly report", mgr, "CALL sp_monthly_revenue_report(2026, 10)")
        expect_error("S05c", "Manager cannot modify data", mgr, "DELETE FROM patient WHERE patient_id=1", None, DENIED)
        expect_error("S05d", "Manager cannot read base tables", mgr, "SELECT * FROM payment LIMIT 1", None, DENIED)
        mgr.close()
    finally:
        with admin.cursor() as cur:
            for name, _ in users.values():
                cur.execute(f"DROP USER IF EXISTS '{name}'@'localhost'")


def main():
    try:
        admin = connect(None)
    except (ConfigError, ConnectionError) as err:
        print("ERROR:", err, file=sys.stderr)
        return 2
    try:
        with admin.cursor() as cur:
            cur.execute("SELECT VERSION() AS v, @@sql_mode AS m")
            info = cur.fetchone()
        print(f"MySQL server version : {info['v']}")
        print(f"sql_mode             : {info['m']}")
        build_database(admin)
        conn = connect(TEST_DB)
        test_procedures(conn)
        test_concurrency(conn)
        test_privileges(admin)
        conn.close()
    finally:
        with admin.cursor() as cur:
            cur.execute(f"DROP DATABASE IF EXISTS {TEST_DB}")
            cur.execute("DROP ROLE IF EXISTS pytest_role_receptionist, pytest_role_doctor, pytest_role_billing, pytest_role_cashier, pytest_role_manager")
        admin.close()

    width = max(len(r[1]) for r in RESULTS)
    print()
    for tid, name, status, expected, actual in RESULTS:
        print(f"{tid:<6} {status:<5} {name:<{width}}  | expected: {expected[:70]} | actual: {actual[:110]}")
    failed = [r for r in RESULTS if r[2] != "PASS"]
    print(f"\nSummary: {len(RESULTS) - len(failed)} PASS, {len(failed)} FAIL out of {len(RESULTS)} tests")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
