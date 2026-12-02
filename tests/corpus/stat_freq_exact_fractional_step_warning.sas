/* One noninteger-frequency warning per PROC FREQ step, worded after the requested
   exact statistics; integer strata and BY groups in the same step keep their
   exact results (SAS 9.4 M9). */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data d; input s r c n; datalines;
1 1 1 1.5
1 1 2 3
1 2 1 2
1 2 2 4
2 1 1 2
2 1 2 3
2 2 1 2
2 2 2 5
;
run;
title 'M1'; proc freq data=d; weight n; tables s*r*c / nopercent norow nocol; exact fisher; run;
title 'M2'; proc freq data=d; by s; weight n; tables r*c / nopercent norow nocol; exact pchi or; run;
title 'M3'; proc freq data=d; weight n; tables r*c s*c/ nopercent norow nocol; exact fisher; run;
