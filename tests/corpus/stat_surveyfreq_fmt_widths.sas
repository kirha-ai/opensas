/* STAT-SURVEYFREQ-001: formatted TABLES columns whose name header is wider
   than the format width (the column widens to the name), and width-less
   BEST., DOLLAR. and COMMA. formats (default widths 12, 6, 6, field padding
   kept). Expected listing: real SAS 9.4 / SAS/STAT 15.4 run of this program
   (batched reference run, 2026-11-29; blank lines at step boundaries dropped
   per the corpus convention). Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data t;
input h c w a b @@;
datalines;
1 1 2 1 1 1 1 2 1 2 1 2 3 2 1 1 2 3 1 1 2 1 1 2 2 2 1 1 1 1 2 2 4 2 2 2 2 4 2 1 2 2 1 3 2 2 1 5 3 1
;
proc format; value af 1='one' 2='two' 3='three'; run;
data t2; set t; abcdefgh=a; abcdefghijkl=a; run;
title 'H1'; proc surveyfreq data=t2; strata h; cluster c; weight w; tables abcdefgh*b; format abcdefgh af.; run;
title 'H2'; proc surveyfreq data=t2; strata h; cluster c; weight w; tables b*abcdefghijkl; format abcdefghijkl af2.; run;
title 'H3'; proc surveyfreq data=t2; strata h; cluster c; weight w; tables abcdefghijkl*b; format abcdefghijkl 3.; run;
title 'W1'; proc surveyfreq data=t; strata h; cluster c; weight w; tables a*b; format a best.; run;
title 'W2'; proc surveyfreq data=t; strata h; cluster c; weight w; tables a*b; format a dollar. b comma.; run;
title 'W3'; proc surveyfreq data=t; strata h; cluster c; weight w; tables b*a; format a comma. b best.; run;
