/* ODS SELECT and EXCLUDE of the PROC FREQ exact chi-square tables and exact
   odds ratio limits. The blocks that survive are the ones real SAS 9.4 M9
   keeps for the same three steps: each exact chi-square test is its own
   table, and a one-way exact test belongs to OneWayChiSq. Invented counts. */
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
title 'select PearsonChiSq OddsRatioExactCL'; ods select PearsonChiSq OddsRatioExactCL; proc freq data=t; weight n; tables a*b / chisq; exact chisq or; run;
title 'exclude LRChiSq'; ods exclude LRChiSq; proc freq data=u; weight n; tables a*b / chisq; exact pchi lrchi; run;
title 'select OneWayChiSq'; ods select OneWayChiSq; proc freq data=t; weight n; tables a / chisq; exact pchi; run;
