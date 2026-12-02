/* FEAT-base-stat-graphics: ANNOTATE= (ANNO=) in the PROC UNIVARIATE statement
 * and in the plot statements adds features to traditional graphs only
 * (Statistical Procedures pp.302, 459: "This option does not apply to ODS
 * Graphics output"). As SAS 9.4M9 does for the same steps, the data set is
 * left unused without a plot statement and with ODS Graphics, whether or not
 * it holds annotate variables: the three steps run, the first prints its
 * Moments table and the other two draw their graphs. Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; do x=1 to 12; output; end; run;
data anno; length function $8 text $20; xsys='1'; ysys='1'; x=50; y=90; function='label'; text='note'; output; run;
data plain; z=1; run;
ods select moments;
proc univariate data=d annotate=anno; var x; run;
ods graphics on;
proc univariate data=d noprint anno=work.anno; var x; histogram x; run;
proc univariate data=d noprint annotate=plain; var x; histogram x / annotate=plain; qqplot x / anno=anno annokey; run;
