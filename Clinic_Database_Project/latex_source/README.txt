LaTeX source of the final report (NEU template, neu.sty).
Compile with:  pdflatex main.tex   (run three times)  -- or upload the folder to Overleaf.
* Sections/*.tex   content of the report (one file per section)
* figures/figNN.png all 44 figures (screenshots by the team, ERD from MySQL Workbench, charts), in order of appearance
* sql/*.sql        the SQL files included in the listings (identical to clinic_db.sql parts)
* code/*.py        Python excerpts shown in section 8
* Images/          logos of NEU, FDA and AEP used on the cover
The cover fields (group, members, date, deliverables line) are in main.tex and Sections/1-Title.tex;
the repository link (macro \RepoURL in main.tex) is empty for now and is not shown on the cover.
