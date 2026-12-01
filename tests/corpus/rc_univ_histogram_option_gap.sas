/* FEAT-base-stat-graphics — HANGING is a documented HISTOGRAM option
   (Statistical Procedures Table 4.8, printed p. 328) that opensas does not
   implement: an opensas gap, exit 2, where it used to exit 1 like a typo.
   expect-rc: 2 */
data h;
  input x @@;
  datalines;
1 2 3 4
;
run;
proc univariate data=h noprint;
  histogram x / hanging noplot;
run;
