/* expect-rc: 2
 * STAT-PLAN-002: Getting Started requests outside the verified scope stay
 * visible errors with no listing of the unsupported part: OUTPUT DATA= with
 * a RANDOM treatment (rc 2 gap, STAT-PLAN-006). (Figure 93.2 exactly as
 * printed, with a second RUN group, is implemented: STAT-PLAN-004.)
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title;
data u; do Drug=1 to 4; output; end; run;
proc plan seed=27371; factors Drug=4; treatments Treatment=4; output data=u out=r; run;
