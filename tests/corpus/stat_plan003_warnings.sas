/* expect-rc: 1
 * STAT-PLAN-003: FACTORS/TREATMENTS selections SAS 9.4 accepts with a
 * WARNING: m OF n with m > n ("m < n for a: setting m = n."; the plan then
 * uses n = m) for RANDOM, CYCLIC (also with an initial block), COMB, PERM, a
 * nested factor and a treatment; non-integer m and/or n truncated (SAS's
 * texts name the other letter). Expected listing: SAS 9.4
 * (SAS/STAT 15.4) runs of these exact statements.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
proc plan seed=27371; factors a=5 of 3; run;
proc plan seed=27371; factors a=2 ordered b=5 of 3 cyclic; run;
proc plan seed=27371; factors a=5 of 3 comb; run;
proc plan seed=1; factors a=3 ordered b=4 of 3 perm; run;
proc plan seed=1; factors a=2 ordered b=4 of 2 cyclic (1 2 3 4); run;
proc plan seed=12345; factors a=2 ordered b=4 of 2; run;
proc plan seed=12345; factors a=2 ordered b=2; treatments t=4 of 3 cyclic; run;
proc plan seed=5; factors a=2.5; run;
proc plan seed=1; factors a=2 of 4.7; run;
proc plan seed=1; factors a=2.5 of 6.2 ordered; run;
