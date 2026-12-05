#!/usr/bin/env python3
"""
Outpatient Clinic - Python reporting and visualisation
======================================================
Reads the corrected views and the stored procedure of the MySQL database `clinic_db`,
prints the results, exports CSV files and draws the charts used in the report.

KPI definitions (identical in SQL, CSV, charts and report)
  * Invoiced amount   : invoices grouped by INVOICE ISSUE DATE
  * Cash received     : payments grouped by PAYMENT DATE (any invoice)
  * Cohort collection : payments recorded so far against the invoices issued in a month
  * Patients served   : COMPLETED appointments grouped by APPOINTMENT DATE
  * Service revenue   : charges (quantity x historical price) of COMPLETED visits;
                        this is charged revenue, NOT profit (no cost data exists)

Usage
    pip install -r requirements.txt
    cp .env.example .env        # then fill in your own MySQL account
    python clinic_report.py [--year 2026 --month 10] [--outdir report_output]
Without --year/--month the month of the most recent payment is used for the daily chart.
Exit codes: 0 success, 1 reconciliation violation found, 2 configuration/connection error.
"""
import argparse
import sys
from pathlib import Path

import matplotlib
matplotlib.use("Agg")                          # headless: no window needed
import matplotlib.pyplot as plt
import pandas as pd
import pymysql

from clinic_config import ConfigError, connect

pd.set_option("display.width", 220)
pd.set_option("display.max_columns", 30)
COLORS = {"invoiced": "#2b6cb0", "received": "#38a169", "visits": "#dd6b20", "patients": "#805ad5",
          "Completed": "#38a169", "Scheduled": "#3182ce", "Cancelled": "#e53e3e",
          "Paid": "#38a169", "Partially Paid": "#ecc94b", "Unpaid": "#e53e3e"}
CREATED = []


# ----------------------------------------------------------------------------
# helpers
# ----------------------------------------------------------------------------
def query_df(conn, sql, params=None):
    """Run a parameterised SELECT and return a DataFrame with numeric columns converted."""
    with conn.cursor() as cur:
        cur.execute(sql, params or ())
        df = pd.DataFrame(cur.fetchall(), columns=[d[0] for d in cur.description])
    for col in df.columns:
        if df[col].dtype == object:
            converted = pd.to_numeric(df[col], errors="coerce")
            if converted.notna().sum() == df[col].notna().sum() and df[col].notna().any():
                df[col] = converted
    return df


def call_revenue_report(conn, year, month):
    """CALL sp_monthly_revenue_report(year, month) -> (kpi_df, daily_df)."""
    with conn.cursor() as cur:
        cur.callproc("sp_monthly_revenue_report", (year, month))
        kpi = pd.DataFrame(cur.fetchall())
        cur.nextset()
        daily = pd.DataFrame(cur.fetchall(), columns=["day_date", "invoiced_amount", "received_amount"])
    for df in (kpi, daily):
        for col in df.columns:
            if col != "day_date":
                df[col] = pd.to_numeric(df[col], errors="coerce")
    return kpi, daily


def save_csv(df, outdir, name):
    path = outdir / "csv" / name
    df.to_csv(path, index=False, encoding="utf-8")
    CREATED.append(path)


def save_chart(fig, outdir, name):
    path = outdir / "charts" / name
    fig.tight_layout()
    fig.savefig(path, dpi=150)
    plt.close(fig)
    CREATED.append(path)


def million(x, _pos=None):
    return f"{x / 1_000_000:.1f}"


def month_index(df):
    """Continuous monthly index (gaps are filled with zero) from a frame with year/month columns."""
    df = df.copy()
    df["period"] = pd.PeriodIndex.from_fields(year=df["year"].astype(int), month=df["month"].astype(int), freq="M")
    df = df.set_index("period").sort_index()
    full = pd.period_range(df.index.min(), df.index.max(), freq="M")
    return df.reindex(full)


def empty_chart(outdir, name, title):
    fig, ax = plt.subplots(figsize=(8, 4))
    ax.text(0.5, 0.5, "No data available", ha="center", va="center", fontsize=14, color="#718096")
    ax.set_title(title); ax.axis("off")
    save_chart(fig, outdir, name)


def heading(text):
    print(f"\n=== {text} ===")


# ----------------------------------------------------------------------------
# reports
# ----------------------------------------------------------------------------
def report_cash_flow(conn, outdir):
    heading("1. Monthly cash flow - invoiced (by issue date) vs cash received (by payment date)")
    flow = query_df(conn, "SELECT * FROM v_revenue_by_month ORDER BY `year`, `month`")
    cohort = query_df(conn, "SELECT * FROM v_invoice_cohort_collection ORDER BY `year`, `month`")
    if flow.empty:
        print("(no invoices or payments)")
        empty_chart(outdir, "01_monthly_cash_flow.png", "Monthly invoiced amount vs cash received")
        return
    print(flow.to_string(index=False))
    heading("1b. Invoice cohorts - collection performance of the invoices issued in each month")
    print(cohort.to_string(index=False))
    save_csv(flow, outdir, "monthly_cash_flow.csv")
    save_csv(cohort, outdir, "invoice_cohort_collection.csv")

    idx = month_index(flow).fillna(0)
    labels = [p.strftime("%b %Y") for p in idx.index]
    fig, ax = plt.subplots(figsize=(9.5, 5.2))
    x, w = range(len(idx)), 0.38
    b1 = ax.bar([i - w / 2 for i in x], idx["total_invoice_amount"], w, label="Invoiced (invoices issued in the month)", color=COLORS["invoiced"])
    b2 = ax.bar([i + w / 2 for i in x], idx["total_paid"], w, label="Cash received (payments dated in the month)", color=COLORS["received"])
    ax.bar_label(b1, labels=[f"{v / 1e6:.2f}" for v in idx["total_invoice_amount"]], fontsize=8, padding=2)
    ax.bar_label(b2, labels=[f"{v / 1e6:.2f}" for v in idx["total_paid"]], fontsize=8, padding=2)
    ax.set_xticks(list(x)); ax.set_xticklabels(labels)
    ax.yaxis.set_major_formatter(plt.FuncFormatter(million))
    ax.set_ylabel("Million VND")
    ax.set_title("Monthly Invoiced Amount vs Cash Received (million VND)")
    ax.legend(loc="upper right", fontsize=9); ax.grid(axis="y", alpha=.3)
    fig.text(0.01, 0.005, "Cash received in a month may relate to invoices issued in earlier months.", fontsize=8, color="#4a5568")
    save_chart(fig, outdir, "01_monthly_cash_flow.png")


def report_patients(conn, outdir):
    heading("2. Patients served per month (completed appointments by appointment date)")
    df = query_df(conn, "SELECT * FROM v_patients_served_by_month ORDER BY `year`, `month`")
    if df.empty:
        print("(no completed appointments)")
        empty_chart(outdir, "02_patients_served.png", "Completed visits and unique patients per month")
        return
    print(df.to_string(index=False))
    save_csv(df, outdir, "patients_served_by_month.csv")
    idx = month_index(df).fillna(0)
    labels = [p.strftime("%b %Y") for p in idx.index]
    fig, ax = plt.subplots(figsize=(9.5, 5))
    x, w = range(len(idx)), 0.38
    b1 = ax.bar([i - w / 2 for i in x], idx["completed_visits"], w, label="Completed visits", color=COLORS["visits"])
    b2 = ax.bar([i + w / 2 for i in x], idx["unique_patients_served"], w, label="Unique patients", color=COLORS["patients"])
    ax.bar_label(b1, fmt="%d", padding=2); ax.bar_label(b2, fmt="%d", padding=2)
    ax.set_xticks(list(x)); ax.set_xticklabels(labels)
    ax.set_ylabel("Count"); ax.set_title("Completed Visits and Unique Patients Served per Month")
    ax.set_ylim(0, max(idx["completed_visits"].max(), 1) + 2)
    ax.legend(); ax.grid(axis="y", alpha=.3)
    save_chart(fig, outdir, "02_patients_served.png")


def report_doctors(conn, outdir):
    heading("3. Doctor workload")
    df = query_df(conn, "SELECT * FROM v_doctor_workload ORDER BY total_appointments DESC, doctor_id")
    if df.empty:
        print("(no doctors)")
        empty_chart(outdir, "03_doctor_workload.png", "Doctor workload by visit status")
        return
    print(df.to_string(index=False))
    save_csv(df, outdir, "doctor_workload.csv")
    fig, ax = plt.subplots(figsize=(10, 5))
    names = df["doctor_name"] + "\n(" + df["specialization"] + ")"
    left = pd.Series(0.0, index=df.index)
    for col, key in (("completed_appointments", "Completed"), ("scheduled_appointments", "Scheduled"), ("cancelled_appointments", "Cancelled")):
        ax.barh(names, df[col], left=left, label=key, color=COLORS[key])
        left = left + df[col]
    for i, total in enumerate(df["total_appointments"]):
        ax.text(total + 0.1, i, str(int(total)), va="center", fontsize=9)
    ax.invert_yaxis()
    ax.set_xlabel("Number of appointments"); ax.set_title("Doctor Workload by Visit Status")
    ax.legend(); ax.grid(axis="x", alpha=.3)
    save_chart(fig, outdir, "03_doctor_workload.png")


def report_invoice_status(conn, outdir):
    heading("4. Invoices by payment status")
    df = query_df(conn, "SELECT payment_status, COUNT(*) AS invoices, SUM(total_amount) AS invoiced_amount, "
                        "SUM(balance_due) AS balance_due FROM v_invoice_balance GROUP BY payment_status ORDER BY payment_status")
    if df.empty:
        print("(no invoices)")
        empty_chart(outdir, "04_invoice_status.png", "Invoices by payment status")
        return
    print(df.to_string(index=False))
    save_csv(df, outdir, "invoice_status.csv")
    fig, ax = plt.subplots(figsize=(6.5, 6))
    ax.pie(df["invoices"], labels=[f"{s}\n({n} invoices)" for s, n in zip(df["payment_status"], df["invoices"])],
           autopct="%1.0f%%", startangle=90, colors=[COLORS[s] for s in df["payment_status"]], wedgeprops={"edgecolor": "white"})
    ax.set_title("Invoices by Payment Status (share of invoice count)")
    save_chart(fig, outdir, "04_invoice_status.png")


def report_payment_methods(conn, outdir):
    heading("5. Payments by method")
    df = query_df(conn, "SELECT payment_method, COUNT(*) AS payments, SUM(amount) AS amount_received "
                        "FROM payment GROUP BY payment_method ORDER BY amount_received DESC")
    if df.empty:
        print("(no payments)")
        empty_chart(outdir, "05_payment_methods.png", "Cash received by payment method")
        return
    df["share_pct"] = (100 * df["amount_received"] / df["amount_received"].sum()).round(2)
    print(df.to_string(index=False))
    save_csv(df, outdir, "payment_methods.csv")
    fig, ax = plt.subplots(figsize=(7.5, 5))
    bars = ax.bar(df["payment_method"], df["amount_received"], color=["#2b6cb0", "#805ad5", "#d69e2e"][:len(df)])
    ax.bar_label(bars, labels=[f"{a / 1e6:.2f}M\n({n} payments, {s:.0f}%)" for a, n, s in zip(df["amount_received"], df["payments"], df["share_pct"])], fontsize=9)
    ax.yaxis.set_major_formatter(plt.FuncFormatter(million))
    ax.set_ylabel("Million VND"); ax.set_title("Cash Received by Payment Method (all payments)")
    ax.set_ylim(0, df["amount_received"].max() * 1.25); ax.grid(axis="y", alpha=.3)
    save_chart(fig, outdir, "05_payment_methods.png")


def report_services(conn, outdir, top_n=10):
    heading(f"6. Services of completed visits - top {top_n} by charged revenue")
    usage = query_df(conn, "SELECT * FROM v_service_usage ORDER BY charged_revenue DESC, service_id")
    save_csv(usage, outdir, "service_usage.csv")
    top = query_df(conn, "SELECT * FROM v_service_usage WHERE times_prescribed > 0 "
                         "ORDER BY charged_revenue DESC, service_id LIMIT %s", (top_n,))
    if top.empty:
        print("(no completed services)")
        empty_chart(outdir, "06_top_services.png", "Top services by charged revenue")
        return
    print(top.to_string(index=False))
    unused = usage[usage["times_prescribed"] == 0]
    print(f"Services never used in a completed visit: {len(unused)}")
    fig, ax = plt.subplots(figsize=(9.5, 5.2))
    bars = ax.barh(top["service_name"], top["charged_revenue"], color="#319795")
    ax.bar_label(bars, labels=[f"{v / 1e6:.2f}M  ({int(t)}x)" for v, t in zip(top["charged_revenue"], top["times_prescribed"])], fontsize=8, padding=3)
    ax.invert_yaxis()
    ax.xaxis.set_major_formatter(plt.FuncFormatter(million))
    ax.set_xlim(0, top["charged_revenue"].max() * 1.2)
    ax.set_xlabel("Charged revenue, million VND (quantity x historical price)")
    ax.set_title(f"Top {top_n} Services by Charged Revenue (completed visits)")
    ax.grid(axis="x", alpha=.3)
    save_chart(fig, outdir, "06_top_services.png")


def report_month(conn, outdir, year, month):
    heading(f"7. CALL sp_monthly_revenue_report({year}, {month})")
    kpi, daily = call_revenue_report(conn, year, month)
    money_cols = {"total_invoiced_amount", "total_payments_received", "cohort_paid_by_month_end",
                  "cohort_outstanding_at_month_end", "cohort_paid_to_date"}
    for name, value in kpi.iloc[0].items():          # one KPI row, printed with sensible formats
        if pd.isna(value):
            text = "NULL"
        elif name in money_cols:
            text = f"{value:,.2f}"
        elif name == "cohort_collection_rate_pct":
            text = f"{value:.2f} %"
        else:
            text = f"{int(value)}"
        print(f"{name:<34}{text:>16}")
    print()
    print(daily.to_string(index=False) if not daily.empty else "(no daily activity in this month)")
    save_csv(kpi, outdir, "kpi_selected_month.csv")
    save_csv(daily, outdir, "daily_cash_flow_selected_month.csv")
    title = f"Cumulative Invoiced vs Received - {pd.Timestamp(year=year, month=month, day=1):%B %Y}"
    if daily.empty:
        empty_chart(outdir, "07_daily_cumulative_cash_flow.png", title)
        return
    daily["day_date"] = pd.to_datetime(daily["day_date"])
    fig, ax = plt.subplots(figsize=(10, 5))
    ax.step(daily["day_date"], daily["invoiced_amount"].cumsum(), where="post", marker="o", color=COLORS["invoiced"], label="Invoiced (cumulative)")
    ax.step(daily["day_date"], daily["received_amount"].cumsum(), where="post", marker="s", color=COLORS["received"], label="Cash received (cumulative)")
    ax.yaxis.set_major_formatter(plt.FuncFormatter(million))
    ax.set_ylabel("Million VND"); ax.set_xlabel("Date"); ax.set_title(title)
    ax.legend(loc="upper left"); ax.grid(alpha=.3)
    fig.autofmt_xdate()
    save_chart(fig, outdir, "07_daily_cumulative_cash_flow.png")


def report_outstanding(conn, outdir):
    heading("8. Invoices with an outstanding balance (v_invoice_balance)")
    df = query_df(conn, "SELECT invoice_id, patient_name, issue_date, total_amount, paid_amount, balance_due, payment_status "
                        "FROM v_invoice_balance WHERE balance_due > %s ORDER BY balance_due DESC, invoice_id", (0,))
    print(df.to_string(index=False) if not df.empty else "(none)")
    print(f"Open invoices: {len(df)}   total outstanding: {df['balance_due'].sum() if not df.empty else 0:,.0f} VND")
    save_csv(df, outdir, "outstanding_invoices.csv")


def report_integrity(conn, outdir):
    heading("9. Reconciliation (v_integrity_checks) - every violation count must be 0")
    df = query_df(conn, "SELECT * FROM v_integrity_checks")
    print(df.to_string(index=False))
    save_csv(df, outdir, "integrity_checks.csv")
    return int(df["violation_count"].sum())


# ----------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(description="Clinic reporting and visualisation")
    ap.add_argument("--year", type=int, help="year for the stored-procedure report (default: month of latest payment)")
    ap.add_argument("--month", type=int, help="month 1-12 for the stored-procedure report")
    ap.add_argument("--outdir", default="report_output", help="output folder (default: report_output)")
    args = ap.parse_args()
    if (args.year is None) != (args.month is None):
        ap.error("--year and --month must be given together")

    outdir = Path(args.outdir)
    (outdir / "charts").mkdir(parents=True, exist_ok=True)
    (outdir / "csv").mkdir(parents=True, exist_ok=True)

    try:
        conn = connect()
    except (ConfigError, ConnectionError) as err:
        print("ERROR:", err, file=sys.stderr)
        return 2
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT VERSION() AS v, DATABASE() AS db")
            info = cur.fetchone()
        print(f"Connected to database '{info['db']}' on MySQL {info['v']}")

        year, month = args.year, args.month
        if year is None:
            with conn.cursor() as cur:
                cur.execute("SELECT YEAR(MAX(payment_date)) AS y, MONTH(MAX(payment_date)) AS m FROM payment")
                row = cur.fetchone()
            year, month = (row["y"], row["m"]) if row["y"] else (pd.Timestamp.today().year, pd.Timestamp.today().month)
            print(f"No month given: using the month of the latest payment ({year}-{month:02d})")

        report_cash_flow(conn, outdir)
        report_patients(conn, outdir)
        report_doctors(conn, outdir)
        report_invoice_status(conn, outdir)
        report_payment_methods(conn, outdir)
        report_services(conn, outdir)
        report_month(conn, outdir, year, month)
        report_outstanding(conn, outdir)
        violations = report_integrity(conn, outdir)
    except pymysql.MySQLError as err:
        print(f"ERROR: database error {err.args[0]}: {err.args[-1]}", file=sys.stderr)
        return 2
    finally:
        conn.close()

    print(f"\nDone. {len(CREATED)} files written under '{outdir}':")
    for p in CREATED:
        print("  ", p.as_posix())
    if violations:
        print(f"WARNING: {violations} reconciliation violation(s) found", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
