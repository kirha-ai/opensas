/* STAT-PLAN-002: Overview and Getting Started of the PLAN chapter: the
 * Getting Started plans (Figure 93.1 Replicate=3 ordered Drug=4; Figure 93.2
 * with a RANDOM treatment, written as one RUN group; Figure 93.3 with its
 * title), the Overview design types (full factorial with and without
 * randomization, deep nesting, a Latin square and a cyclic (7,3,1) BIB via
 * CYCLIC treatments, COMB treatments, several plans per step) and RANDOM
 * treatments: interleaved with the lowest plot factor, m OF n, m above the
 * lowest factor, two random treatments, mixed with CYCLIC/ORDERED, under an
 * ORDERED, CYCLIC, PERM or nested random plot factor. Titles repeat on every
 * plan page. Expected listing: SAS 9.4 (SAS/STAT 15.4) runs of these exact
 * statements (random stream: classic RANUNI, end seeds also matched).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Completely Randomized Design';
proc plan seed=27371; factors Unit=12; run;
title;
proc plan seed=27371; factors Drug=4; run;
proc plan seed=27371; factors Replicate=3 ordered Drug=4; run;
proc plan seed=5; factors A=2 ordered B=3 ordered C=2 ordered; run;
proc plan seed=5; factors A=2 B=3 C=2; run;
proc plan seed=5; factors a=2 b=2 c=2 d=3; run;
proc plan seed=5; factors Row=4 ordered Col=4 ordered; treatments Tmt=4 cyclic; run;
proc plan seed=5; factors Block=7 ordered Plot=3 ordered; treatments Tmt=3 of 7 cyclic (1 2 4); run;
proc plan seed=5; factors Block=4 ordered Plot=3; treatments Tmt=3 of 4 comb; run;
proc plan seed=5; factors p=3 perm; factors c=2 of 4 comb; factors r=5; run;
proc plan seed=5; factors Unit=8; treatments T1=8 cyclic (1 1 2 2 1 1 2 2) T2=8 cyclic (1 2 1 2 1 2 1 2); run;
title;
proc plan seed=27371; factors Replicate=3 ordered Drug=4; treatments Treatment=4; run;
proc plan seed=27371; factors Drug=4; treatments Treatment=4; run;
proc plan seed=27371; factors a=2 ordered b=4 ordered; treatments t=4; run;
proc plan seed=27371; factors a=2 ordered b=3; treatments t=3 of 6; run;
proc plan seed=27371; factors a=2 ordered b=3; treatments t=5; run;
proc plan seed=27371; factors a=2 ordered b=3; treatments t=3 u=3; run;
proc plan seed=27371; factors a=2 ordered b=3; treatments t=3 cyclic u=3; run;
proc plan seed=27371; factors a=2 ordered b=3; treatments t=3 u=3 ordered; run;
proc plan seed=27371; factors a=2 b=3; treatments t=3; run;
proc plan seed=27371; factors a=2 ordered b=3 of 5; treatments t=3; run;
proc plan seed=27371; factors a=2 ordered b=3 cyclic; treatments t=3; run;
proc plan seed=27371; factors a=2 ordered b=3 perm; treatments t=3; run;
proc plan seed=27371 ordered; factors a=2 b=3 random; treatments t=3 random; run;
proc plan seed=27371; factors a=2 ordered b=3; treatments t=3; output out=o; run;
title 'Completely Randomized Design';
proc plan seed=27371; factors a=2 ordered; factors b=3 ordered; run;
title;
