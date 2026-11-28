/* STAT-PLAN-001: PROC PLAN statement (SEED=, ORDERED, repeated SEED=),
 * FACTORS RANDOM / ORDERED / CYCLIC selections (m OF n, initial block,
 * increment, nesting), TREATMENTS with CYCLIC / ORDERED selections, and the
 * factor-information and plan listings, including LINESIZE= wrapping of a
 * single factor, and the clock-derived seed when SEED= is absent or <= 0
 * (deterministic ORDERED plans), a repeated TREATMENTS (the last one is
 * used), TREATMENTS per FACTORS plan, and NOPRINT on one of two plans. Expected listing: SAS 9.4 (SAS/STAT 15.4) runs of these
 * exact statements; the random plans also pin SAS's RANUNI stream order.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
proc plan seed=12345; factors a=3 b=2; run;
proc plan seed=27371; factors a=3 b=2; run;
proc plan seed=27371; factors t=5 of 15; run;
proc plan seed=27371; factors t=3 of 4; run;
proc plan seed=27371 ordered; factors a=3 b=4 random; run;
proc plan seed=2147483646; factors a=6; run;
proc plan seed=27371; factors a=1; run;
proc plan seed=27371; factors a=4 cyclic; run;
proc plan seed=27371 seed=5; factors a=3; run;
proc plan seed=27371; factors Replicate=3 ordered Drug=4; run;
proc plan seed=1; factors Block=2 ordered Plot=2 Sub=3; run;
proc plan seed=1; factors a=2 ordered b=4 of 8 cyclic (5 6 7 8) 2; run;
proc plan seed=1; factors a=3 ordered b=3 cyclic; run;
proc plan seed=1; factors a=3 b=2 cyclic; run;
proc plan seed=1; factors a=2 ordered c=3 ordered; treatments t=3 cyclic u=3 ordered; run;
proc plan seed=1; factors a=2 c=3; treatments t=4 cyclic; run;
proc plan seed=1; factors a=2 cyclic (1 2); run;
proc plan seed=1; factors LongFactorName=3; run;
proc plan seed=1; factors a=15; run;
options linesize=64;
proc plan seed=1; factors a=40; run;
options linesize=160;
proc plan seed=1; factors a=3; factors b=2; run;
proc plan; factors a=3 ordered; run;
proc plan seed=0; factors a=3 ordered; run;
proc plan seed=1; factors a=3 ordered; treatments t=3 cyclic; treatments u=3 ordered; run;
proc plan seed=1; factors a=2 ordered; treatments t=2 cyclic; factors b=3 ordered; treatments u=3 cyclic; run;
proc plan seed=1; factors a=3 b=2 ordered / noprint; factors c=2 ordered; output out=o6; run;
