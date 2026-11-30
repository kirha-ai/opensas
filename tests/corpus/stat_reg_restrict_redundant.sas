/* S154 physical p.8594: a restriction PROC REG cannot apply is listed with
   zero DF and zero estimate. Real SAS 9.4 (2026-11-28): a redundant (x=0,
   2*x=0) or inconsistent (x=0, x=1) later equation prints RESTRICT 0 0 0 . .
   and the fit uses the earlier x=0 only. Hand check: x=0 gives b_z=14/10=1.4
   (X'X slopes [[10,8],[8,10]], X'y slopes (22,14)), SSE=56-19.6=36.4, df 2. */
ods graphics off;
data sample;
input x z y;
datalines;
-2 -1 6
-1 -2 8
1 2 10
2 1 16
;
proc reg data=sample;
model y=x z;
restrict x=0, 2*x=0;
run;
quit;
proc reg data=sample;
model y=x z;
restrict x=0, x=1;
run;
quit;
