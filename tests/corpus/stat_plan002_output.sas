/* STAT-PLAN-002: OUT= observation counts and values of RANDOM-treatment
 * plans, the Getting Started plans' end seeds, and the hand-worked case
 * seed=27371 Drug=4 / Treatment=4 (8 RANUNI draws interleaved Drug, Treatment
 * per position: Drug 3 1 2 4, Treatment 2 1 3 4, end seed 2006061736; the
 * worked stream is in the plan.zig test of the same ticket). Expected values:
 * SAS 9.4 (SAS/STAT 15.4) listings and logs of these statements.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
proc plan seed=27371; factors Drug=4 / noprint; treatments Treatment=4; output out=h; run;
proc print data=h; run;
proc plan seed=27371; factors a=2 ordered b=3 / noprint; treatments t=3; output out=o; run;
proc print data=o; run;
proc plan seed=27371; factors Replicate=3 ordered Drug=4 / noprint; treatments Treatment=4; output out=g2; run;
proc plan seed=27371; factors Replicate=3 ordered Drug=4 / noprint; run;
proc plan seed=27371; factors a=2 ordered b=3 / noprint; treatments t=3 u=3; run;
proc plan seed=27371; factors a=2 b=3 / noprint; treatments t=3; run;
proc plan seed=27371; factors a=2 ordered b=3 perm / noprint; treatments t=3; run;
