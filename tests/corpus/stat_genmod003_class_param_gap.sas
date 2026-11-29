/* expect-rc: 2
   STAT-GENMOD-003 boundary: CLASS DESCENDING/ORDER=/REF= with the GLM
   parameterization and the full-rank PARAM=REFERENCE/EFFECT are
   implemented, but the other parameterizations (ORDINAL, POLYNOMIAL,
   ORTH*, pp.3515-3516) are not. The step must fail
   visibly (D-009 gap) and print no table at all. Data: invented. */
options nocenter;
title;
data t;
input g $ x r n;
datalines;
a 1 0 10
a 2 1 12
b 1 4 10
b 2 6 12
c 1 3 10
c 2 7 12
;
proc genmod data=t;
class g(ref='a') / param=ordinal;
model r/n = x g / dist = bin;
run;
