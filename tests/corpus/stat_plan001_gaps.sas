/* expect-rc: 2
 * STAT-PLAN-001: valid PROC PLAN requests outside the verified scope fail
 * visibly with no listing: PERM and COMB (STAT-PLAN-003), RANDOM treatments and
 * TREATMENTS before FACTORS (STAT-PLAN-004), OUTPUT value settings
 * (STAT-PLAN-006), m greater than n, a nested plan wider than LINESIZE=,
 * a later plan without its own TREATMENTS, a repeated OUTPUT and OUTPUT
 * DATA= with TREATMENTS.
 */
options nosyntaxcheck;
proc plan seed=1; treatments t=3; factors a=3; run;
proc plan seed=1; factors a=3 perm; run;
proc plan seed=1; factors a=3 of 5 comb; run;
proc plan seed=1; factors a=3; treatments t=3; run;
proc plan seed=1; factors a=3; output out=o a nvals=(10 20 30); run;
proc plan seed=1; factors a=3 of 2; run;
options linesize=64;
proc plan seed=1; factors a=3 b=30; run;
options linesize=160;
proc plan seed=1; factors a=2 ordered; treatments t=2 cyclic; factors b=3 ordered; run;
proc plan seed=1; factors a=3 ordered; output out=o1; output out=o2; run;
proc plan seed=1; factors a=2 ordered; treatments t=2 cyclic; output data=o1 out=y; run;
