/* expect-rc: 1
 * STAT-PLAN-001: user errors in PROC PLAN declarations fail visibly with no
 * listing. Message texts are SAS 9.4's for the zero m, duplicate factor
 * names, non-integer SEED=, too-small treatment m and the DATA= variable
 * checks. Invented data.
 */
options nosyntaxcheck;
data d; input a b c $; datalines;
1 1 x
;
proc plan seed=27371; factors a=0; run;
proc plan seed=27371; factors a=3 a=2; run;
proc plan seed=27371.7; factors a=6; run;
proc plan seed=27371; factors u=3; treatments t=2; run;
proc plan seed=1; factors a=3 q=2 / noprint; output data=d out=o3; run;
proc plan seed=1; factors c=3 / noprint; output data=d out=o4; run;
proc plan seed=1 foo; factors a=3; run;
proc plan seed=1; factors a=3; output data=d; run;
proc plan seed=1; factors a=3 cyclic (1 2); run;
proc plan seed=1; factors a=3 / bogus; run;
proc plan seed=1; factors a=3; output data=nosuch out=o9; run;
