/* expect-rc: 1
 * STAT-PLAN-005: random-stream order of the OUTPUT RANDOM association maps
 * (Randomizing Designs, p.7587) in the remaining cases: TREATMENTS together
 * with RANDOM selections (T1-T3), a RUN group after an earlier one (R1-R4)
 * and a RUN group with several plans (M1-M3), each over seeds 1, 12345 and
 * 777. Rule: the maps are drawn just before the last plan of the group, after
 * that plan's SEED= restart (TREATMENTS) and after every earlier plan/group.
 * Expected words and end seeds: one SAS 9.4 (SAS/STAT 15.4) run of these
 * statements (written there through a macro over the seed); M2 has SAS's
 * user error for its first plan (treatments narrower than a=3), hence rc 1.
 * The end seeds 858616159, 1784684910, 1424824973 (3 draws: R1-R4 first
 * groups, R2's end) and 2081507258, 1565263655, 275953275 (R4 second
 * groups, M2's end) are not counted: opensas logs one end-seed NOTE per RUN
 * group, SAS one per procedure (STAT-PLAN-004 ponytail in plan.zig).
 */
options nosyntaxcheck nodate nonumber nocenter linesize=120 pagesize=max;
title;
title "T1 seed=1"; proc plan seed=1; factors a=3 b=2; treatments t=2 cyclic; output out=t1 a random; run; proc print data=t1; run;
title "T2 seed=1"; proc plan seed=1; factors a=3 ordered b=2 ordered; treatments t=3 random; output out=t2 a random; run; proc print data=t2; run;
title "T3 seed=1"; proc plan seed=1; factors a=3 b=2; treatments t=3 random; output out=t3 b random t random; run; proc print data=t3; run;
title "R1 seed=1"; proc plan seed=1; factors a=3; run; factors b=3; output out=r1 b random; run; quit; proc print data=r1; run;
title "R2 seed=1"; proc plan seed=1; factors a=3; run; factors r=3 ordered; treatments t=3 cyclic; output out=r2 t random; run; quit; proc print data=r2; run;
title "R3 seed=1"; proc plan seed=1; factors a=3; run; factors r=3; treatments t=3 random; output out=r3 r random; run; quit; proc print data=r3; run;
title "R4 seed=1"; proc plan seed=1; factors a=3; run; factors r=3 ordered; output out=r4 r random; run; factors q=2; output out=r4b q random; run; quit; proc print data=r4; run; proc print data=r4b; run;
title "M1 seed=1"; proc plan seed=1; factors a=3; factors b=3; output out=m1 b random; run; proc print data=m1; run;
title "M2 seed=1"; proc plan seed=1; factors a=3; factors b=2; treatments t=2 random; output out=m2 b random; run; proc print data=m2; run;
title "M3 seed=1"; proc plan seed=1; factors a=3 ordered; treatments u=3 cyclic; factors b=3; output out=m3 b random; run; proc print data=m3; run;
title "T1 seed=12345"; proc plan seed=12345; factors a=3 b=2; treatments t=2 cyclic; output out=t1 a random; run; proc print data=t1; run;
title "T2 seed=12345"; proc plan seed=12345; factors a=3 ordered b=2 ordered; treatments t=3 random; output out=t2 a random; run; proc print data=t2; run;
title "T3 seed=12345"; proc plan seed=12345; factors a=3 b=2; treatments t=3 random; output out=t3 b random t random; run; proc print data=t3; run;
title "R1 seed=12345"; proc plan seed=12345; factors a=3; run; factors b=3; output out=r1 b random; run; quit; proc print data=r1; run;
title "R2 seed=12345"; proc plan seed=12345; factors a=3; run; factors r=3 ordered; treatments t=3 cyclic; output out=r2 t random; run; quit; proc print data=r2; run;
title "R3 seed=12345"; proc plan seed=12345; factors a=3; run; factors r=3; treatments t=3 random; output out=r3 r random; run; quit; proc print data=r3; run;
title "R4 seed=12345"; proc plan seed=12345; factors a=3; run; factors r=3 ordered; output out=r4 r random; run; factors q=2; output out=r4b q random; run; quit; proc print data=r4; run; proc print data=r4b; run;
title "M1 seed=12345"; proc plan seed=12345; factors a=3; factors b=3; output out=m1 b random; run; proc print data=m1; run;
title "M2 seed=12345"; proc plan seed=12345; factors a=3; factors b=2; treatments t=2 random; output out=m2 b random; run; proc print data=m2; run;
title "M3 seed=12345"; proc plan seed=12345; factors a=3 ordered; treatments u=3 cyclic; factors b=3; output out=m3 b random; run; proc print data=m3; run;
title "T1 seed=777"; proc plan seed=777; factors a=3 b=2; treatments t=2 cyclic; output out=t1 a random; run; proc print data=t1; run;
title "T2 seed=777"; proc plan seed=777; factors a=3 ordered b=2 ordered; treatments t=3 random; output out=t2 a random; run; proc print data=t2; run;
title "T3 seed=777"; proc plan seed=777; factors a=3 b=2; treatments t=3 random; output out=t3 b random t random; run; proc print data=t3; run;
title "R1 seed=777"; proc plan seed=777; factors a=3; run; factors b=3; output out=r1 b random; run; quit; proc print data=r1; run;
title "R2 seed=777"; proc plan seed=777; factors a=3; run; factors r=3 ordered; treatments t=3 cyclic; output out=r2 t random; run; quit; proc print data=r2; run;
title "R3 seed=777"; proc plan seed=777; factors a=3; run; factors r=3; treatments t=3 random; output out=r3 r random; run; quit; proc print data=r3; run;
title "R4 seed=777"; proc plan seed=777; factors a=3; run; factors r=3 ordered; output out=r4 r random; run; factors q=2; output out=r4b q random; run; quit; proc print data=r4; run; proc print data=r4b; run;
title "M1 seed=777"; proc plan seed=777; factors a=3; factors b=3; output out=m1 b random; run; proc print data=m1; run;
title "M2 seed=777"; proc plan seed=777; factors a=3; factors b=2; treatments t=2 random; output out=m2 b random; run; proc print data=m2; run;
title "M3 seed=777"; proc plan seed=777; factors a=3 ordered; treatments u=3 cyclic; factors b=3; output out=m3 b random; run; proc print data=m3; run;
