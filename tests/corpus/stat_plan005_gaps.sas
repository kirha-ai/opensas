/* expect-rc: 2
 * STAT-PLAN-005: NVALS=/CVALS= value settings of the OUTPUT association
 * (Example 93.4, first part) stay a visible STAT-PLAN-006 gap with no
 * output data set; a name that is not a factor of the plan is an error.
 * A RANDOM association whose last plan is not produced (its treatments are
 * narrower than its lowest plot factor) is not verified and stays a gap.
 * (The former stream-order gaps are verified in stat_plan005_streams.)
 */
options nosyntaxcheck nodate nonumber nocenter;
title;
proc plan seed=1; factors Row=2 ordered Col=2 ordered; output out=g4 Row cvals=('x' 'y') random; run;
proc plan seed=1; factors a=3; output out=g5 zz random; run;
proc plan seed=1; factors a=2; factors b=3; treatments t=2 random; output out=g6 b random; run;
