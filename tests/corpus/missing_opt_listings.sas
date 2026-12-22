/* GAP-missingmore: OPTIONS MISSING='X' in procedure listings. Real SAS 9.4
   M9 (SAS Studio) for this program:
   - MEANS: a missing CLASS level prints X, and so does a statistic that is
     missing (Std Dev of one observation, the Mean of none);
   - FREQ: the missing level of a one-way table, of a LIST table and of a
     crosstabulation column prints X (TABLES / MISSING);
   - TABULATE: a missing data CELL prints X, but a missing CLASS level still
     prints a period (SAS shows `.` there under MISSING='X');
   - a special missing keeps its letter everywhere. */
options missing='X';
data d;
  input g $ h x y;
  datalines;
a 1 1 10
a . 2 .
b 1 . 30
b 2 4 40
c .A . .
;
proc means data=d; class h / missing; var x y; run;
proc means data=d n mean; var x; where x=.; run;
proc freq data=d; tables h / missing; tables g*h / missing list; tables g*h / missing norow nocol nopercent; run;
proc tabulate data=d missing; class h; var x y; table h, x*(n mean) y*sum; run;
