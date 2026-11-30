/* expect-rc: 1 */
/* S154 physical pp.8593–8595. Real SAS 9.4 (2026-11-28): restrict x=50 with a
   free intercept makes SSE exceed the corrected total, so model SS, MS, F,
   R-Square and Adj R-Sq print `.` and the log has "WARNING: Negative model
   sum of squares occurs..." (rc 1). Hand check: b0=10, x fixed at 50,
   b_z=(14-8*50)/10=-38.6, SSE=7956.4, DF_E=2. */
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
restrict x=50;
run;
quit;
