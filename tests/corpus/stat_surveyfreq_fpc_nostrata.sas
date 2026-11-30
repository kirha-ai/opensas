/* STAT-SURVEYFREQ-001: RATE= and TOTAL= data sets without a STRATA statement:
   the single observation's _RATE_ / _TOTAL_ applies to the whole sample
   (finite population correction 1-f); a zero standard deviation of a weighted
   frequency prints 0. Expected listing: real SAS 9.4 / SAS/STAT 15.4 run of
   this program (batched reference run, 2026-11-29; blank lines at step
   boundaries dropped per the corpus convention). Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data t;
input h c w a b @@;
datalines;
1 1 2 1 1 1 1 2 1 2 1 2 3 2 1 1 2 3 1 1 2 1 1 2 2 2 1 1 1 1 2 2 4 2 2 2 2 4 2 1 2 2 1 3 2 2 1 5 3 1
;
data r1; _rate_=.1; run;
data r2; _rate_=25; run;
data t1; _total_=40; run;
data t3; _total_=3; run;
title 'U1 RATE'; proc surveyfreq data=t rate=r1; cluster c; weight w; tables a*b; run;
title 'U2 RATEPCT'; proc surveyfreq data=t rate=r2; weight w; tables a*b / row; run;
title 'U3 TOTAL'; proc surveyfreq data=t total=t1; cluster c; weight w; tables a*b; run;
title 'U4 TOTALOBS'; proc surveyfreq data=t total=t3; cluster c; weight w; tables a*b; run;
