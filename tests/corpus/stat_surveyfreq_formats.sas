/* STAT-SURVEYFREQ-001: formatted TABLES variables (attached format or FORMAT
   statement): levels are the formatted values (a VALUE format grouping several
   values gives one level), ordered by the lowest internal value or with
   ORDER=FORMATTED by the formatted text; formatted columns are left-aligned,
   max(header, 5, format width) wide, texts keep their field padding; missing
   values excluded (Frequency Missing) or, under MISSING, a formatted level
   ordered first. Formatted BY-group tables; formatted STRATA values define the
   strata. Expected listing: real SAS 9.4 / SAS/STAT 15.4 run of this program
   (batched reference run, 2026-11-29; blank lines at step boundaries dropped
   per the corpus convention). Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data t;
input h c w a b @@;
datalines;
1 1 2 1 1 1 1 2 1 2 1 2 3 2 1 1 2 3 1 1 2 1 1 2 2 2 1 1 1 1 2 2 4 2 2 2 2 4 2 1 2 2 1 3 2 2 1 5 3 1
;
proc format; value af 1='one' 2='two' 3='three'; value bf 1='zz' 2='aa'; value grp 1,2='low' 3='high';
value lf 1='first level' 2='second' 3='third'; value $cf '1','2'='c-low' '3'='c-high'; value pm low-0='neg' 0<-high='pos'; value hf 1,2='all'; run;
data tf; set t; format b bf.; run;
data t2; set t; length ca $2; ca=put(a,1.); n=a-2; if _n_=4 then b=.; run;
data tm; set t; if _n_=2 then a=.; run;
data th; set t; format h hf.; run;
title 'P1 FMTSTMT'; proc surveyfreq data=t; strata h; cluster c; weight w; tables a*b; format a af. b bf.; run;
title 'P2 FMTATTACHED'; proc surveyfreq data=tf; strata h; cluster c; weight w; tables a*b; run;
title 'P3 ORDERFMT'; proc surveyfreq data=t order=formatted; strata h; cluster c; weight w; tables a*b; format a af. b bf.; run;
title 'P4 GROUPFMT'; proc surveyfreq data=t; strata h; cluster c; weight w; tables a*b; format a grp.; run;
title 'P5 LONGLAB'; proc surveyfreq data=t; strata h; cluster c; weight w; tables a*b / row; format a lf.; run;
title 'P6 WIDTH8'; proc surveyfreq data=t; strata h; cluster c; weight w; tables a*b; format a af8. b 3.; run;
title 'P7 WIDTH2'; proc surveyfreq data=t; strata h; cluster c; weight w; tables a*b; format a af2.; run;
title 'P8 CHARGRP'; proc surveyfreq data=t2; strata h; cluster c; weight w; tables ca*b / row; format ca $cf.; run;
title 'P9 RANGEFMT'; proc surveyfreq data=t2; strata h; cluster c; weight w; tables n*b; format n pm.; run;
title 'P10 COLFMT'; proc surveyfreq data=t; strata h; cluster c; weight w; tables b*a; format a af7.; run;
title 'P11 FMTMISS'; proc surveyfreq data=tm; strata h; cluster c; weight w; tables a*b; format a af.; run;
title 'P12 FMTMISSOPT'; proc surveyfreq data=tm missing; strata h; cluster c; weight w; tables a*b; format a af.; run;
title 'P13 FMTBY'; proc surveyfreq data=t order=formatted; by h; cluster c; weight w; tables a*b; format a af.; run;
title 'P14 FMTSTRATA'; proc surveyfreq data=th; strata h; cluster c; weight w; tables a*b; run;
