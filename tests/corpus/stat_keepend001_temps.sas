/* STAT-KEEPEND-001: KEEP, KEEP=, RENAME and RENAME= naming DATA step
 * temporaries (SET END=/IN=/NOBS=/POINT=, MERGE and UPDATE IN=, FIRST./LAST.,
 * _N_/_ERROR_). Listing and log counts come from one SAS 9.4 run of this
 * program (2026-11-29): a temporary is never written, even when KEEP names it
 * or the step assigns it; the KEEP statement is silent, while an output KEEP=
 * or a RENAME (statement or option) of a temporary warns "has never been
 * referenced". opensas prints the message without the final period.
 * Invented data.
 */
options nodate nonumber ls=100;
data s; input g x; datalines;
1 10
1 20
2 30
;
data t; input g y; datalines;
1 5
2 6
;
title 'K01 set end keep stmt';
data o1; set s end=e; keep x e; run; proc print data=o1; run;
title 'K02 set in keep stmt';
data o2; set s(in=f); keep x f; run; proc print data=o2; run;
title 'K03 set nobs keep stmt';
data o3; set s nobs=n; keep x n; run; proc print data=o3; run;
title 'K04 set point keep stmt';
data o4; do i=1 to 3 by 2; set s point=i; output; end; stop; keep i x; run; proc print data=o4; run;
title 'K05 point+nobs keep both';
data o5; do i=1 to n by 2; set s point=i nobs=n; output; end; stop; keep i n x; run; proc print data=o5; run;
title 'K06 output keep= end';
data o6(keep=x e); set s end=e; run; proc print data=o6; run;
title 'K07 output keep= in';
data o7(keep=x f); set s(in=f); run; proc print data=o7; run;
title 'K08 output keep= nobs';
data o8(keep=x n); set s nobs=n; run; proc print data=o8; run;
title 'K09 output keep= point';
data o9(keep=i x); do i=1 to 3 by 2; set s point=i; output; end; stop; run; proc print data=o9; run;
title 'K10 merge in keep';
data o10; merge s(in=a) t(in=b); by g; keep g x y a b; run; proc print data=o10; run;
title 'K11 by first last keep';
data o11; set s; by g; keep x first.g last.g; run; proc print data=o11; run;
title 'K12 rename stmt end with keep';
data o12; set s end=e; keep x e; rename e=ee; run; proc print data=o12; run;
title 'K13 rename stmt nobs';
data o13; set s nobs=n; rename n=nn; run; proc print data=o13; run;
title 'K14 output rename= nobs';
data o14(rename=(n=nn)); set s nobs=n; run; proc print data=o14; run;
title 'K15 keep _n_ _error_';
data o15; set s; keep x _n_ _error_; run; proc print data=o15; run;
title 'K17 end= copied to var';
data o17; set s end=e; last=e; keep x last; run; proc print data=o17; run;
title 'K18 update in keep';
data o18; update t(in=a) t(in=b); by g; keep g y a b; run; proc print data=o18; run;
title 'K20 output keep= nobs plus stmt keep';
data o20(keep=x n); set s nobs=n; keep x n; run; proc print data=o20; run;
title 'K21 end= assigned then kept';
data o21; set s end=e; e=5; keep x e; run; proc print data=o21; run;
title 'K23 keep nobs only from set with no keep other';
data o23; set s nobs=n; m=n; keep n m; run; proc print data=o23; run;
title 'K24 second set stmt end';
data o24; set s; set t end=z; keep x y z; run; proc print data=o24; run;
title 'K25 keep in var with output drop=';
data o25(drop=x); set s(in=f); keep x g f; run; proc print data=o25; run;
