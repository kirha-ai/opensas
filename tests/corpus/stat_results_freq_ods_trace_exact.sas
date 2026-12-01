/* ODS TRACE for the PROC FREQ exact chi-square tables and exact odds ratio
   limits: PearsonChiSq, LRChiSq, MHChiSq, FishersExact and OddsRatioExactCL
   for a crosstabulation; for a one-way table the exact test is part of
   OneWayChiSq / OneWayLRChiSq. Names, labels, templates, paths and order are
   the records SAS 9.4 M9 writes for this program (Base SAS Procedures Guide:
   Statistical Procedures, FREQ, "ODS Table Names", pp. 248-252).
   Invented counts. */
options nodate nonumber;
ods graphics off;
data t; input a b s n @@; datalines;
1 1 1 5 1 2 1 3 2 1 1 2 2 2 1 6 1 1 2 4 1 2 2 4 2 1 2 3 2 2 2 5
;
data u; input a b n @@; datalines;
1 1 5 1 2 3 1 3 2 2 1 2 2 2 6 2 3 4 3 1 1 3 2 3 3 3 7
;
data st3; input s a b n @@; datalines;
1 1 1 10 1 1 2 4 1 1 3 2 1 2 1 3 1 2 2 9 1 2 3 5 1 3 1 1 1 3 2 6 1 3 3 11
2 1 1 8 2 1 2 5 2 1 3 3 2 2 1 4 2 2 2 7 2 2 3 6 2 3 1 2 2 3 2 5 2 3 3 9
;
ods trace on;
title 'T1'; proc freq data=t; weight n; tables a*b / chisq; exact pchi lrchi mhchi fisher; run;
title 'T2'; proc freq data=t; weight n; tables a*b / chisq; exact chisq or; run;
title 'T3'; proc freq data=u; weight n; tables a*b; exact fisher pchi / point midp; run;
title 'T4'; proc freq data=t; weight n; by s; tables a*b / chisq; exact fisher; run;
title 'T5'; proc freq data=t; weight n; tables s*a*b / chisq; exact pchi; run;
title 'T6'; proc freq data=t; weight n; tables a / chisq; tables a*b / chisq; exact pchi; run;
title 'T7'; proc freq data=t; weight n; tables a*b / chisq cmh; exact or fisher; run;
title 'T8'; proc freq data=t; weight n; tables a*b / agree; exact or; run;
title 'T9'; proc freq data=t; weight n; tables a*b / measures; exact or; run;
title 'T10'; proc freq data=t; weight n; tables a b / chisq(lrchi); exact chisq; run;
title 'T11'; proc freq data=u; weight n; tables a*b / chisq trend jt agree; exact lrchi; run;
title 'T12'; proc freq data=u; weight n; tables a*b / chisq; exact pchi lrchi / pformat=8.6; run;
ods trace off;
