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
