# Final academic evaluation (strict reviewer)

Rubric of the improvement brief. The "before" score is the preliminary evaluation (≈ 8.8/10) given by the team; the "after"
score is a conservative estimate based on the actual quality, assignment compliance and the available verification evidence.

| Category | Max | Before (est.) | After (est.) | Justification |
|---|---:|---:|---:|---|
| A – Analysis and design | 2.5 | 2.1 | 2.4 | ERD matches the schema; FDs, candidate keys, 2NF/3NF steps and a table-by-table 3NF proof; lossless join and dependency preservation; derived attributes justified. Not 2.5: the analysis is manual (no automated FD check) and BCNF is only an observation. |
| B – MySQL implementation | 2.0 | 1.7 | 1.9 | 8 tables, full constraints, generated columns, sample data above all minimums, verified on real MySQL 8.0.46 with strict mode. Not 2.0: executed on one server version/OS only. |
| C – Views, procedures, triggers | 3.0 | 2.4 | 2.8 | 8 views, 4 procedures, 3 functions, 15 triggers with locking and historical pricing; rules enforced for every path; 128 automated tests incl. concurrency with a negative control. Not 3.0: no refund subsystem, MySQL error 1644 is generic, no deadlock testing under load. |
| Python integration | 1.5 | 1.2 | 1.4 | No hard-coded credentials, error handling, parameterized queries, reproducible outputs, 7 charts/11 CSV from corrected logic, own test runner. Not 1.5: no packaging/CLI tests beyond the runs recorded, charts are static PNG. |
| Report, testing, deliverables | 1.0 | 0.8 | 0.9 | Complete report with real Workbench and terminal screenshots, traceability matrix, honest limitations, README, change log, clean package. Held back because the repository link is not yet available and wide terminal screenshots are small on the printed page. |
| **Total** | **10.0** | **8.2–8.8** | **≈ 9.4** | Reaches about 9.5 once the team can explain the design in the oral defence and adds the repository link; 10/10 is not claimed. |

## Resolved issues
All eight mandatory technical items (2.1–2.8) were implemented and tested; see `CHANGELOG.md`.

## Additional improvements found during the audit
Meaningless view filters removed; transaction control removed from `sp_create_invoice`; race-free double-booking prevention; guard
on derived invoice columns; column-level privileges; "profitability" wording removed; evidence labelling corrected; reconciliation view.

## Remaining weaknesses
* Verified on MySQL 8.0.46 only (Linux verification environment and the team's Windows computer); other MySQL versions and macOS were not tested.
* Wide terminal screenshots (Figures 25–28, 42–43) are small on a printed page; the full results are in Appendices A and B and the screenshot files keep their resolution.
* Synthetic, small data; no performance (EXPLAIN) evaluation.
* No due dates, refunds or cost data, so "overdue" and "profit" cannot be analysed.
* The report was rendered with LibreOffice; it was not opened in Microsoft Word.
* The table of contents page numbers are fixed values computed from the LibreOffice rendering; Word may paginate slightly differently.

## Unverified execution claims (none are claimed as verified)
Other MySQL versions; macOS; deadlock behaviour under heavy load; Word pagination.

## Actions required before submission
1. Add the repository link when it is available (it is intentionally not shown on the LaTeX cover for now).
2. Open the DOCX in Word, check pagination and update the page numbers of the table of contents if they differ.
3. Be ready to explain the 3NF steps, the trigger locking order and the KPI definitions in the oral defence.
