/* expect-rc: 2
   STAT-SCORE-002 boundary: PROC FACTOR OUTSTAT= with a BY statement (the
   per-group SCORE coefficient rows a BY-group PROC SCORE would read) is not
   verified (owned by STAT-FACTOR-008), so the producer step must fail
   visibly (D-009 gap) and create no data set. Data: invented. */
options nocenter;
title;
data T; input g x y @@; datalines;
1 1 1 1 2 3 1 3 2 1 4 4 2 1 2 2 2 1 2 3 4 2 4 3
;
proc factor data=T score outstat=TS noprint; var x y; by g; run;
