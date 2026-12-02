/* FEAT-base-stat-graphics: ODS TRACE places each PROC FREQ graph among the
 * tables of its scope. The 67 records below are, in order, those of SAS 9.4M9
 * for the same five steps: the frequency and mosaic plots follow the
 * crosstabulation (or one-way) table, the agreement and deviation plots the
 * statistics of their table, and the odds ratio, relative risk and kappa
 * plots the across-strata tables. A graph of stratum M of multiway request N
 * is Freq.TableMofN.<name>; the across-strata plots stay under Freq.TableN.
 * Invented counts. */
options nodate nonumber linesize=120 pagesize=max;
ods listing gpath="%sysfunc(pathname(work))";
data r; do s=1 to 2; do a=1 to 2; do b=1 to 2; n=s+a*b+mod(a+b,2)*3; output; end; end; end; run;
ods graphics on;
ods trace on;
title 'Q1';
proc freq data=r; weight n; tables s*a*b / agree plots=agreeplot; run;
title 'Q2';
proc freq data=r; weight n; tables s*a*b / chisq plots=(freqplot mosaicplot); run;
title 'Q3';
proc freq data=r; weight n; tables s*a*b / chisq agree relrisk plots=all; run;
title 'Q4';
proc freq data=r; weight n; tables a*b a / chisq agree plots=all; run;
title 'Q5';
proc freq data=r; weight n; by s; tables a*b / chisq plots=freqplot; run;
