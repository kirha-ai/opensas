/* FEAT-base-stat-graphics — CPROP=color is a documented HISTOGRAM option
   (Statistical Procedures Table 4.8, printed p. 330) that opensas does not
   implement: an opensas gap, exit 2, where an unknown option exits 1 like a
   typo. The fixture formerly pinned HANGING, drawn since (see
   stat_graphics_univ_hist_hanging).
   expect-rc: 2 */
data h;
  input x g @@;
  datalines;
1 1 2 1 3 2 4 2
;
run;
proc univariate data=h noprint;
  class g;
  histogram x / cprop=red noplot;
run;
