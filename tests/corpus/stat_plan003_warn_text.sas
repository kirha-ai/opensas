/* expect-rc: 1
 * STAT-PLAN-003: the WARNING texts SAS 9.4 logs for m OF n with m > n and
 * for non-integer m / n (SAS's texts name the other letter; m's first), and
 * that a later step still runs. Plans: stat_plan003_warnings.sas.
 */
options nosyntaxcheck;
proc plan seed=27371; factors a=5 of 3 / noprint; run;
proc plan seed=12345; factors a=2 ordered b=2 / noprint; treatments t=4 of 3 cyclic; run;
proc plan seed=5; factors c=2.5 / noprint; run;
proc plan seed=1; factors d=2 of 4.7 / noprint; run;
proc plan seed=1; factors e=2.5 of 6.2 ordered / noprint; output out=o; run;
