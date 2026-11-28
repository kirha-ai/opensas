/* STAT-SQL-001 part 1 — the PROC SQL listing underlines the column headings
   with ONE continuous run of dashes from the first column's start to the last
   column's end (gutters included). Expected output: a real SAS 9.4 run of this
   program (2026-11-28), token for token (opensas omits the blank lines SAS
   prints around each listing — a separate layout gap). The cases keep every column as wide
   in opensas as in SAS (header-wide or format-wide), so the dash count is
   pinned exactly: a single column, two numeric columns with explicit format
   widths, a numeric + char column, and two listings in one step. Invented data. */
options nodate nonumber nocenter linesize=132 pagesize=max;
title;
data t;
  length code $4;
  x = 1; z = 1.5; code = 'ab';   output;
  x = 22; z = .;  code = 'abcd'; output;
run;
proc sql;
  select count(*) as Observations from t;
  select x format=3., z format=best4. from t;
  select x as Quantity format=8., code from t;
quit;
proc sql;
  select sum(x) as TotalAmount format=11.2 from t;
quit;
