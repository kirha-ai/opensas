/* STAT-SURVEYFREQ-001: ORDER=FORMATTED with MISSING: every level, missing ones
   included, is ordered by its formatted text (a missing value under a VALUE
   format is its padded unformatted text, e.g. "     ."; unformatted numbers
   as right-aligned BEST12. text, so _ sorts after A..Z and digits).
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
proc format; value af 1='one' 2='two' 3='three'; value df 1='-one' 2='-two' 3='-three'; value $cf '1','2'='c-low' '3'='c-high'; run;
data tm; set t; if _n_=2 then a=.; if _n_=5 then a=.A; run;
data tz; set t; if _n_=2 then a=._; if _n_=5 then a=.Z; run;
data t2; set t; length ca $1; ca=put(a,1.); if _n_=4 then ca=' '; run;
title 'O1'; proc surveyfreq data=tm order=formatted missing; strata h; cluster c; weight w; tables a*b; format a df.; run;
title 'O3'; proc surveyfreq data=tm order=formatted missing; strata h; cluster c; weight w; tables a*b; format a af.; run;
title 'O4'; proc surveyfreq data=tm order=formatted missing; strata h; cluster c; weight w; tables b*a; run;
title 'M4'; proc surveyfreq data=t2 order=formatted missing; strata h; cluster c; weight w; tables ca*b; format ca $cf.; run;
title 'M5'; proc surveyfreq data=tz order=formatted missing; strata h; cluster c; weight w; tables a*b; run;
title 'M8'; proc surveyfreq data=tz order=formatted missing; strata h; cluster c; weight w; tables a*b; format a dollar.; run;
