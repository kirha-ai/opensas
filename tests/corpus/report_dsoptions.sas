/* PROC REPORT DATA= with data set options (GH#71).
   Base SAS Procedures Guide, "Data Set Options" (printed p.23): any procedure
   that reads a data set accepts data set options in parentheses after its name;
   PROC REPORT DATA= (printed pp.2111, 2118) names the input data set. So each
   report below prints exactly what the same step would print for a data set
   already subset / reshaped that way:
     where=    rows that satisfy the predicate            (B, C, D)
     obs=      the first two observations                 (A, B)
     firstobs= from the third observation on              (C, D)
     keep=     the two kept columns, no COLUMN statement
     drop=     every column but the dropped one, no COLUMN statement
     rename=   COLUMN and DEFINE use the NEW name; the header shows it
   Invented data. */
data items;
  length grp $4 status $4;
  input grp $ status $ val;
  datalines;
A PASS 10
B FAIL 20
C FAIL 30
D HOLD 40
;
run;

title 'where=';
proc report data=items(where=(status ne 'PASS')) nowd;
  column grp val; define grp / display; define val / display;
run;

title 'where= with IN';
proc report data=items(where=(grp in ('A','D'))) nowd;
  column grp val; define grp / display; define val / display;
run;

title 'obs=';
proc report data=items(obs=2) nowd;
  column grp val; define grp / display; define val / display;
run;

title 'firstobs=';
proc report data=items(firstobs=3) nowd;
  column grp val; define grp / display; define val / display;
run;

title 'keep=';
proc report data=items(keep=grp val) nowd;
run;

title 'drop=';
proc report data=items(drop=status) nowd;
run;

title 'rename=';
proc report data=items(rename=(val=v2)) nowd;
  column grp v2; define grp / display; define v2 / display 'Renamed';
run;
