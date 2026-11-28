/* expect-rc: 2 */
/* STAT-REG-007 loud gaps (real SAS 9.4 behaviour recorded 2026-11-28):
   aliased models (SAS lists an unapplied-looking RESTRICT with missing SE),
   fully constrained NOINT systems (needs the NOINT R-Square note), a
   negative model SS with a free intercept (not SAS-verified), several
   interactive RESTRICT statements in one RUN group (not SAS-verified), and
   DELETE of a restricted variable (SAS: "ERROR: Variable z cannot be
   deleted because it is used in a RESTRICT statement." then refits). */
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
proc reg data=sample; model y=x z w; restrict x=0; run; quit;
proc reg data=sample; model y=x z / noint; restrict x=1, z=0; run; quit;
proc reg data=sample; model y=x z; restrict x=50; run; quit;
proc reg data=sample noprint; model y=x z; restrict x=0; run; restrict z=0; restrict x=0; print; run; quit;
proc reg data=sample noprint; model y=x z; restrict z=0; run; delete z; run; quit;
