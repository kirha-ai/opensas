/* expect-rc: 2 */
/* STAT-REG-007 loud gaps (real SAS 9.4 behaviour recorded 2026-11-28):
   INTERCEPT restrictions (SAS switches to Uncorrected Total and prints
   "NOTE: Restrictions on intercept. R-Square is redefined."), aliased
   models, fully constrained NOINT systems, interactive RESTRICT (SAS
   replaces the earlier RUN group's restrictions) and DELETE of a restricted
   variable (SAS: "ERROR: Variable z cannot be deleted because it is used in
   a RESTRICT statement."). */
options nosyntaxcheck;
ods graphics off;
data sample;
input x z y;
w=x+z;
datalines;
-2 -1 6
-1 -2 8
1 2 10
2 1 16
;
proc reg data=sample; model y=x z; restrict intercept=10; run; quit;
proc reg data=sample; model y=x z w; restrict x=0; run; quit;
proc reg data=sample; model y=x z / noint; restrict x=0; restrict z=0; run; quit;
proc reg data=sample noprint; model y=x z; restrict x=0; run; restrict z=0; run; quit;
proc reg data=sample noprint; model y=x z; restrict z=0; run; delete z; run; quit;
