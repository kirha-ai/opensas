/* EXACT RISKDIFF, METHOD=SCORE (default) and SCORE2: the score p-values are
   not monotone in the difference, so the accepted differences can have gaps;
   each limit is the outermost boundary of the accepted set (p. 190). Six
   requests on invented tables where the boundary nearest the estimate is
   0.03 to 0.10 away from the limit. Expected values are the four-decimal
   limits SAS 9.4 M9 lists. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data sample;
  input g r c n;
  datalines;
1 1 1 4
1 1 2 3
1 2 1 0
1 2 2 2
2 1 1 7
2 1 2 3
2 2 1 3
2 2 2 1
3 1 1 0
3 1 2 3
3 2 1 3
3 2 2 8
4 1 1 8
4 1 2 5
4 2 1 1
4 2 2 3
5 1 1 7
5 1 2 1
5 2 1 1
5 2 2 1
6 1 1 4
6 1 2 3
6 2 1 0
6 2 2 2
;
run;
title 'T1 score alpha=.05';
proc freq data=sample; where g=1; weight n / zeros; tables r*c / riskdiff alpha=.05; exact riskdiff(method=score); run;
title 'T2 score alpha=.05';
proc freq data=sample; where g=2; weight n / zeros; tables r*c / riskdiff alpha=.05; exact riskdiff(method=score); run;
title 'T3 score alpha=.05';
proc freq data=sample; where g=3; weight n / zeros; tables r*c / riskdiff alpha=.05; exact riskdiff(method=score); run;
title 'T4 score2 alpha=.05';
proc freq data=sample; where g=4; weight n / zeros; tables r*c / riskdiff alpha=.05; exact riskdiff(method=score2); run;
title 'T5 score2 alpha=.2';
proc freq data=sample; where g=5; weight n / zeros; tables r*c / riskdiff alpha=.2; exact riskdiff(method=score2); run;
title 'T6 score2 alpha=.2';
proc freq data=sample; where g=6; weight n / zeros; tables r*c / riskdiff alpha=.2; exact riskdiff(method=score2); run;
