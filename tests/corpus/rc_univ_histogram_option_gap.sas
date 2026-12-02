/* FEAT-base-stat-graphics — CPROP=color is a documented HISTOGRAM option
   (Statistical Procedures Table 4.8, printed p. 330). With ODS Graphics it
   draws the proportion bars; its color belongs to the traditional graph
   (ODS Graphics off, GOUT=), which opensas does not color: an opensas gap,
   exit 2, where an unknown option exits 1 like a typo. The fixture formerly
   pinned HANGING, then CPROP=color under ODS Graphics, both drawn since.
   expect-rc: 2 */
data h;
  input x g @@;
  datalines;
1 1 2 1 3 2 4 2
;
run;
ods graphics off;
proc univariate data=h noprint gout=work.c;
  class g;
  histogram x / cprop=red;
run;
