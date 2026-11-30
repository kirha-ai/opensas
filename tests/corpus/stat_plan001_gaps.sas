/* expect-rc: 2
 * STAT-PLAN-001: valid PROC PLAN requests outside the verified scope fail
 * visibly with no listing: OUTPUT value settings (STAT-PLAN-006), a nested
 * plan wider than LINESIZE=, a repeated OUTPUT and OUTPUT DATA= with
 * TREATMENTS. (TREATMENTS before FACTORS and a later plan without its own
 * TREATMENTS are implemented: STAT-PLAN-004.)
 */
options nosyntaxcheck;
proc plan seed=1; factors a=3; output out=o a nvals=(10 20 30); run;
options linesize=64;
proc plan seed=1; factors a=3 b=30; run;
options linesize=160;
proc plan seed=1; factors a=3 ordered; output out=o1; output out=o2; run;
proc plan seed=1; factors a=2 ordered; treatments t=2 cyclic; output data=o1 out=y; run;
