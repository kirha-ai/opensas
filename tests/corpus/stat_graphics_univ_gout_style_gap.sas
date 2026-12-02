/* expect-rc: 2
 * FEAT-base-stat-graphics: a traditional-only appearance option (CFILL=)
 * has no effect on ODS Graphics output, but it does shape the traditional
 * histogram that GOUT= saves. That drawing is not implemented, so the step
 * stops instead of saving a graph without the requested appearance. */
options nodate nonumber;
data d; input x @@; datalines;
1 2 3 4 5 6 7 8
;
ods graphics off;
proc univariate data=d noprint gout=work.cat; var x; histogram x / cfill=red; run;
