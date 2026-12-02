/* expect-rc: 2
 * FEAT-base-stat-graphics: ANNOTATE= on a traditional graph (ODS Graphics
 * off, GOUT=). SAS draws the annotation on the graph; this build does not
 * interpret annotate data sets, so the step stops instead of saving a graph
 * without its annotation. Invented data. */
options nodate nonumber;
data d; do x=1 to 12; output; end; run;
data anno; length function $8 text $20; xsys='1'; ysys='1'; x=50; y=90; function='label'; text='note'; output; run;
ods graphics off;
proc univariate data=d noprint annotate=anno gout=work.c1; var x; histogram x; run;
