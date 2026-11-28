/* expect-rc: 2
 * STAT-PLAN-002: Getting Started requests outside the verified scope stay
 * visible errors with no listing of the unsupported part: OUTPUT DATA= with
 * a RANDOM treatment (rc 2 gap, STAT-PLAN-006), and Figure 93.2 exactly as
 * printed -- a second FACTORS/TREATMENTS group after the first RUN
 * (interactive use, STAT-PLAN-004; SAS 9.4 restarts that group from SEED=,
 * end seed 1400568975 after 24 draws). The interactive form currently stops
 * at the open-code ERROR; the first RUN group's plan is listed.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title;
data u; do Drug=1 to 4; output; end; run;
proc plan seed=27371; factors Drug=4; treatments Treatment=4; output data=u out=r; run;
proc plan seed=27371;
   factors Replicate=3 ordered Drug=4;
run;
   factors Replicate=3 ordered Drug=4;
   treatments Treatment=4;
run;
