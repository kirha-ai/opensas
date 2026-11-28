/* expect-rc: 2
 * STAT-PLAN-005: OUTPUT RANDOM association cases whose random stream order
 * is not verified against SAS stay visible gaps with no output data set:
 * TREATMENTS together with a RANDOM selection (a plan with treatments
 * restarts from SEED=), a RUN group after an earlier one, and a group with
 * several plans; NVALS=/CVALS= value settings (Example 93.4, first part)
 * stay STAT-PLAN-006. A name that is not a factor of the plan is an error.
 */
options nosyntaxcheck nodate nonumber nocenter;
title;
proc plan seed=1; factors a=3 b=2; treatments t=2 cyclic; output out=g1 a random; run;
proc plan seed=1; factors a=3; run; factors b=2; output out=g2 b random; run; quit;
proc plan seed=1; factors a=3; factors b=2; output out=g3 b random; run;
proc plan seed=1; factors Row=2 ordered Col=2 ordered; output out=g4 Row cvals=('x' 'y') random; run;
proc plan seed=1; factors a=3; output out=g5 zz random; run;
