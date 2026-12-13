/* PROC REPORT: a data set option group on DATA= followed by a proc-statement
   layout option (HEADLINE) — the group must not end the header scan (GH#71);
   HEADLINE underlines the headers with dashes. The listing is identical to a
   SAS 9.4 run of this program. Invented data. */
data items;
  length grp $4;
  input grp $ val;
  datalines;
A 10
B 20
C 30
;
run;

proc report data=items(obs=2) nowd;
  column grp val; define grp / display; define val / display;
run;

proc report data=items(obs=2) nowd headline;
  column grp val; define grp / display; define val / display;
run;
