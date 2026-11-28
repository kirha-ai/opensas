/* expect-rc: 2
 * STAT-PLAN-005: NVALS=/CVALS= value settings of the OUTPUT association
 * (Example 93.4, first part) stay a visible STAT-PLAN-006 gap with no
 * output data set. (The former stream-order gaps are verified in
 * stat_plan005_streams, a skipped last plan and unknown OUTPUT names in
 * stat_plan005_skipped.)
 */
options nosyntaxcheck nodate nonumber nocenter;
title;
proc plan seed=1; factors Row=2 ordered Col=2 ordered; output out=g4 Row cvals=('x' 'y') random; run;
