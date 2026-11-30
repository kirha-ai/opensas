/* expect-rc: 2
 * FEAT-base-stat-graphics: the line printer side-by-side box plots that PLOTS
 * prints after the last BY group scale their axis to PAGESIZE by rules that
 * are not established, so the step stops before listing anything instead of
 * omitting the plot. NOBYPLOT or ODS Graphics is the supported route. */
options nodate nonumber;
ods graphics off;
data d; input g x @@; datalines;
0 2 0 5 0 5 0 9 1 8 1 13 1 12 1 17
;
proc univariate data=d plots; by g; var x; run;
