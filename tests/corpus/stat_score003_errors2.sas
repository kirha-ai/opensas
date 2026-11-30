/* expect-rc: 1
   STAT-SCORE-003 user error (message verified with SAS 9.4): without a VAR
   statement every numeric SCORE= variable is used, so the OUTEST= _RMSE_
   and Intercept must exist on DATA=; SAS reports "In the DATA= data set,
   cannot find the variable _RMSE_ from the SCORE= data set." and the same
   for Intercept, and stops the step. No listing. Data: invented. */
options nocenter;
title;
data h; input x y; datalines;
1 2
2 4
3 5
;
proc reg data=h outest=e noprint; model y=x; run;
proc score data=h score=e out=o2 type=parms; run;
