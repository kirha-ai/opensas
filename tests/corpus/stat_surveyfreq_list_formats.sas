/* STAT-SURVEYFREQ-001: STRATA / LIST with formatted STRATA variables (numeric:
   values left-aligned, header right-aligned; character: both left-aligned;
   width max(name, format width), texts truncated to an explicit width; strata
   in the order of their internal values) and with special missing STRATA
   values under MISSING (order . A, shown as the letter).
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
proc format; value hf 1='north zone' 2='s'; value hn 1='n' 2='s'; value hr 1='z' 2='a';
value $rf 'north'='N-region' 'southeast'='SE'; run;
data t2; set t; length region $9; region=ifc(h=1,'north','southeast'); run;
data ts; set t; if _n_ in (1,2) then h=.A; if _n_=3 then h=.; run;
title 'L1'; proc surveyfreq data=t; strata h / list; cluster c; weight w; tables a*b; format h hf.; run;
title 'L2'; proc surveyfreq data=t; strata h / list; cluster c; weight w; tables a*b; format h hn.; run;
title 'L3'; proc surveyfreq data=t; strata h / list; cluster c; weight w; tables a*b; format h z3.; run;
title 'L4'; proc surveyfreq data=t2; strata region / list; cluster c; weight w; tables a*b; format region $rf.; run;
title 'L5'; proc surveyfreq data=t2; strata h region / list; cluster c; weight w; tables a*b; format h hn.; run;
title 'L6'; proc surveyfreq data=ts missing; strata h / list; cluster c; weight w; tables a*b; run;
title 'L7'; proc surveyfreq data=ts missing; strata h / list; weight w; tables a*b; run;
title 'M1'; proc surveyfreq data=t; strata h / list; cluster c; weight w; tables a*b; format h hr.; run;
title 'M2'; proc surveyfreq data=t; strata h / list; cluster c; weight w; tables a*b; format h hf12.; run;
title 'M3'; proc surveyfreq data=t2; strata region / list; cluster c; weight w; tables a*b; format region $rf3.; run;
