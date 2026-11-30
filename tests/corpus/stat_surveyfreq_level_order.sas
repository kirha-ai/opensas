/* STAT-SURVEYFREQ-001: level order and MISSING levels. MISSING: a blank
   character level first, special missing levels (. then .A) first in internal
   order, the missing level in data order (ORDER=DATA) or by frequency
   (ORDER=FREQ). ORDER=FREQ counts the unweighted frequencies of the table's
   observations (after nonpositive-weight and missing-value exclusions) per BY
   group, ties in their order of first appearance there. ORDER=FORMATTED of an
   unformatted number (BEST12. text). Expected listing: real SAS 9.4 /
   SAS/STAT 15.4 run of this program (batched reference run, 2026-11-29; blank
   lines at step boundaries dropped per the corpus convention). Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data t;
input h c w a b @@;
datalines;
1 1 2 1 1 1 1 2 1 2 1 2 3 2 1 1 2 3 1 1 2 1 1 2 2 2 1 1 1 1 2 2 4 2 2 2 2 4 2 1 2 2 1 3 2 2 1 5 3 1
;
data t2; set t; length ca $2 region $9; ca=put(a,1.); if _n_=4 then ca=' '; region=ifc(h=1,'north','southeast'); n=a-2; if a=3 then a=10; run;
data tw; set t; if _n_=2 then w=0; run;
data tm; set t; if _n_=2 then b=.; run;
data ts; set t; if _n_=2 then b=.a; if _n_=5 then b=.; run;
data tr; set t2; if _n_=4 then b=.; run;
title 'Q1 CHARMISS'; proc surveyfreq data=t2 missing; strata h; cluster c; weight w; tables ca*b; run;
title 'Q2 SPECMISS'; proc surveyfreq data=ts missing; strata h; cluster c; weight w; tables a*b; run;
title 'Q3 FREQMISSOPT'; proc surveyfreq data=tm order=freq missing; strata h; cluster c; weight w; tables a*b; run;
title 'Q4 DATAMISS'; proc surveyfreq data=tm order=data missing; strata h; cluster c; weight w; tables a*b; run;
title 'Q5 FREQBY'; proc surveyfreq data=t order=freq; by h; cluster c; weight w; tables a*b; run;
title 'Q6 FREQEXCL'; proc surveyfreq data=tw order=freq; strata h; cluster c; weight w; tables a*b; run;
title 'Q7 FREQMISS'; proc surveyfreq data=tm order=freq; strata h; cluster c; weight w; tables a*b; run;
title 'Q8 ORDFMTNUM'; proc surveyfreq data=t2 order=formatted; strata h; cluster c; weight w; tables a*b; run;
title 'Q9 NEGFMT'; proc surveyfreq data=t2 order=formatted; strata h; cluster c; weight w; tables n*b; run;
title 'Q10 CHARROW'; proc surveyfreq data=tr; strata h; cluster c; weight w; tables region*b; run;
