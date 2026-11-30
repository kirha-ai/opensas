/* S154 physical pp.8593–8595. RESTRICT equations involving INTERCEPT.
   Real SAS 9.4 (2026-11-28) prints "NOTE: Restrictions on intercept.
   R-Square is redefined." and the NOINT-form ANOVA: Uncorrected Total DF n,
   Model DF = p - q, R-Square = 1-SSE/USS, Adj R-Sq = 1-(SSE/USS)*n/DF_E;
   a negative model SS (SSE > USS) prints `.` for SS, MS, F, R-Square.
   A restriction-fixed nonzero parameter has SE 0 and t Infty, Pr <.0001.
   Hand check step 3 (intercept=10, x=2, z=0): residuals (0,0,-2,2), SSE=8,
   DF_E=4, USS=456, model SS 448. Step 4 (intercept=100): SSE=32404. */
ods graphics off;
data five;
input x z y;
datalines;
-2 -1 6
-1 -2 8
1 2 10
2 1 16
3 -1 9
;
data four;
set five(obs=4);
run;
proc reg data=five;
model y=x z;
restrict intercept=10;
run;
quit;
proc reg data=five;
model y=x z;
restrict intercept+x=12;
run;
quit;
proc reg data=four;
model y=x z;
restrict intercept=10, x=2, z=0;
run;
quit;
proc reg data=four;
model y=x z;
restrict intercept=100;
run;
quit;
