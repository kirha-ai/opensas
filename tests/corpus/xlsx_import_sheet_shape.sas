/* What PROC IMPORT DBMS=XLSX makes of a whole sheet — fixed with
   FEAT-importrange (GH#144), because a cell area is read by the same rules
   and the reader got four of them wrong, silently:
     - a row with no cells was DROPPED and the first row that had cells became
       the names; SAS starts at A1 and keeps every row (sheet Gap);
     - a string cell holding digits made a NUMERIC column; SAS goes by the
       cell's type (sheet Str: n is character, and m — a number and a string
       — is character with the number as its text);
     - a blank name cell became VARn; SAS uses the column letter (Sty: C);
     - a repeated name became name0; SAS writes name_1, name_2 (sheet Dup,
       where X collides case-insensitively and a literal x_1 is taken).
   Also here: an empty `<c/>` cell counts as used (Sty has them in rows 3 and
   5 and in C2 — four observations, three columns), a `<row/>` element with
   no cells does not (Rows has them at 5 and 7 — two observations), and the
   sheet with no SHEET= or RANGE= is the first one.

   Workbook: tests/corpus/includes/import_range.xlsx (invented data).
     Gap:  rows 1-2 absent / A3 k, B3 v / 1 a / row 5 absent / 2 b
     Str:  n c m / "12" p 5 / "7" q "five"      ("12" and "7" are strings)
     Sty:  k v / 1 a <empty C2> / <empty A3,B3> / row 4 absent / <empty A5>
     Dup:  x x X x_1 x / 1 2 3 4 5
     Rows: k / 1 / 2 / <row 5/> / <row 7/>
     Num:  B1 n / 1234567.125 / 0.30000000000000004 / 1.0E-3 as stored text
   EVERY result is a SAS 9.4 M9 run (Linux, UTF-8, VALIDVARNAME=V7) of this
   program against the same workbook bytes; only PROC PRINT's column layout
   is opensas's own. */
%macro show(ds);
  proc contents data=&ds out=_c(keep=name type length varnum) noprint; run;
  proc sort data=_c; by varnum; run;
  data _null_; file print; put "== &ds"; run;
  proc print data=_c noobs; run;
  proc print data=&ds; run;
%mend;
%let wb=tests/corpus/includes/import_range.xlsx;

proc import datafile="&wb" out=gap dbms=xlsx replace; sheet="Gap"; run;
%show(gap)
proc import datafile="&wb" out=gap3 dbms=xlsx replace; range="Gap$A3:0"; run;
%show(gap3)
proc import datafile="&wb" out=str dbms=xlsx replace; sheet="Str"; run;
%show(str)
proc import datafile="&wb" out=sty dbms=xlsx replace; sheet="Sty"; run;
%show(sty)
proc import datafile="&wb" out=dup dbms=xlsx replace; sheet="Dup"; run;
%show(dup)
proc import datafile="&wb" out=dup2 dbms=xlsx replace; range="Dup$B1:0"; run;
%show(dup2)
proc import datafile="&wb" out=rws dbms=xlsx replace; sheet="Rows"; run;
%show(rws)
/* a numeric column: the stored text is read as a number, format BEST. */
proc import datafile="&wb" out=num dbms=xlsx replace; range="Num$B1:B4"; run;
%show(num)
/* the first sheet, all of it: title and header rows are data, so every
   column is character */
proc import datafile="&wb" out=first dbms=xlsx replace; run;
%show(first)
