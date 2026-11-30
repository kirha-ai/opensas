/* STAT-SURVEYFREQ-001: RATE= and TOTAL= data sets with several observations
   and no STRATA statement: the first observation applies to the whole sample.
   Expected listing: real SAS 9.4 / SAS/STAT 15.4 run of this program
   (batched reference run, 2026-11-29; blank lines at step boundaries dropped
   per the corpus convention). Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data t;
input h c w a b @@;
datalines;
1 1 2 1 1 1 1 2 1 2 1 2 3 2 1 1 2 3 1 1 2 1 1 2 2 2 1 1 1 1 2 2 4 2 2 2 2 4 2 1 2 2 1 3 2 2 1 5 3 1
;
data r2; input _rate_; datalines;
0.1
0.3
;
data tot2; input _total_; datalines;
40
50
;
title 'R1'; proc surveyfreq data=t rate=r2; cluster c; weight w; tables a*b; run;
title 'R2'; proc surveyfreq data=t total=tot2; cluster c; weight w; tables a*b; run;
