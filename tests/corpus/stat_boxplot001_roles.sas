/* expect-rc: 1
 * STAT-BOXPLOT-001: variable roles, BY boundaries and missing values (S154
 * ch.32 pp.1377-1378, 1411, 1416), messages verified against a SAS 9.4 run
 * of the same invented data: missing group values and missing analysis
 * values are not analyzed; group values must increase ("ERROR: The values of
 * the group variable g are not sorted in increasing order in the data set
 * A." and the NOTE recommending PROC SORT, rc 1) and SAS goes on with the
 * next PLOT statement and BY group; a chart with no nonmissing value gives a
 * WARNING. The procedure prints nothing (its graphs are ODS graphs), so the
 * expected listing is empty, as in the SAS run.
 */
options nodate nonumber nocenter;
title; footnote;
ods listing gpath="%sysfunc(pathname(work))";
data a;
  input g y z c $;
  datalines;
1 5 1 a
1 3 2 a
2 7 3 b
. 9 4 b
2 . 5 c
1 4 6 c
3 . 7 d
3 . 8 d
;
run;
ods graphics on;
proc boxplot data=a;
  plot (y z)*g;
  id c;
  by z;
  by c notsorted;
run;
proc boxplot data=a;
  plot y*g;
  plot z*c;
run;
ods graphics off;
