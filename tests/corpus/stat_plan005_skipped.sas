/* expect-rc: 1
 * STAT-PLAN-005: OUTPUT RANDOM association and OUT= when the last plan is
 * skipped by the treatments-width ERROR (L1-L7, S1-S6: alone, last of
 * several plans, after earlier RUN groups, a later group after a skipped
 * one), each over seeds 1, 12345 and 777. Verified rules: the SEED= restart
 * of a plan with treatments happens even when the plan is skipped; a
 * skipped last plan still draws its RANDOM maps (over n, factors then
 * treatments); its OUT= data set has the plan's factor and treatment
 * variables and 0 observations. Also: one TREATMENTS statement after 3 or 4
 * plans attaches to the first and the last of them only (P3, P4, P3R); an
 * OUTPUT name that is not a factor of the last plan is a WARNING and is
 * ignored (Z1, Z2, L1A). Expected words, data set NOTEs, diagnostics and
 * end seeds: SAS 9.4 (SAS/STAT 15.4) runs of these statements (written
 * there through a macro over the seed, with PROC PRINT also run on the
 * empty data sets: SAS lists nothing for them). rc 1 from the user errors.
 * End seeds that also occur as an intermediate RUN-group NOTE in opensas
 * (one NOTE per RUN group, STAT-PLAN-004 ponytail) are not counted.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=120 pagesize=max;
title "L1 seed=1"; proc plan seed=1; factors a=2; factors b=3; treatments t=2 random; output out=l1 b random; run;
title "L1A seed=1"; proc plan seed=1; factors a=2; factors b=3; treatments t=2 random; output out=l1a a random; run;
title "L1O seed=1"; proc plan seed=1; factors a=2; factors b=3; treatments t=2 random; output out=l1o; run;
title "L3 seed=1"; proc plan seed=1; factors a=2; factors b=3; factors c=2; treatments t=2 random; output out=l3 c random t random; run; proc print data=l3; run;
title "L5 seed=1"; proc plan seed=1; factors x=3; run; factors a=2; factors b=3; treatments t=2 random; output out=l5 b random; run; quit;
title "L6 seed=1"; proc plan seed=1; factors b=3; treatments t=2 random; output out=l6 b random; run;
title "L7 seed=1"; proc plan seed=1; factors x=3; run; factors b=3; treatments t=2 cyclic; output out=l7 b random; run; quit;
title "P4 seed=1"; proc plan seed=1; factors a=2 ordered; factors b=2 ordered; factors c=2 ordered; factors d=2 ordered; treatments t=2 cyclic; run;
title "P3 seed=1"; proc plan seed=1; factors a=2 ordered; factors b=2 ordered; factors c=2 ordered; treatments t=2 cyclic; run;
title "P3R seed=1"; proc plan seed=1; factors a=2; factors b=3; factors c=2; treatments t=2 random; run;
title "Z1 seed=1"; proc plan seed=1; factors a=3; output out=z1 zz random; run; proc print data=z1; run;
title "Z2 seed=1"; proc plan seed=1; factors a=3; output out=z2 zz random a random; run; proc print data=z2; run;
title "S1 seed=1"; proc plan seed=1; factors b=3; treatments t=2 cyclic; output out=s1 t random b random; run;
title "S2 seed=1"; proc plan seed=1; factors b=3; treatments t=2 random; output out=s2 t random; run;
title "S3 seed=1"; proc plan seed=1; factors b=3; treatments t=2 random; output out=s3 b ordered; run;
title "S4 seed=1"; proc plan seed=1; factors x=3; run; factors b=3; treatments t=2 random; output out=s4; run; quit;
title "S5 seed=1"; proc plan seed=1; factors b=3; treatments t=2 random; run; factors y=3; output out=s5 y random; run; quit; proc print data=s5; run;
title "S6 seed=1"; proc plan seed=1; factors b=2 of 4; treatments t=1 random; output out=s6 b random; run;
title "L1 seed=12345"; proc plan seed=12345; factors a=2; factors b=3; treatments t=2 random; output out=l1 b random; run;
title "L1A seed=12345"; proc plan seed=12345; factors a=2; factors b=3; treatments t=2 random; output out=l1a a random; run;
title "L1O seed=12345"; proc plan seed=12345; factors a=2; factors b=3; treatments t=2 random; output out=l1o; run;
title "L3 seed=12345"; proc plan seed=12345; factors a=2; factors b=3; factors c=2; treatments t=2 random; output out=l3 c random t random; run; proc print data=l3; run;
title "L5 seed=12345"; proc plan seed=12345; factors x=3; run; factors a=2; factors b=3; treatments t=2 random; output out=l5 b random; run; quit;
title "L6 seed=12345"; proc plan seed=12345; factors b=3; treatments t=2 random; output out=l6 b random; run;
title "L7 seed=12345"; proc plan seed=12345; factors x=3; run; factors b=3; treatments t=2 cyclic; output out=l7 b random; run; quit;
title "P4 seed=12345"; proc plan seed=12345; factors a=2 ordered; factors b=2 ordered; factors c=2 ordered; factors d=2 ordered; treatments t=2 cyclic; run;
title "P3 seed=12345"; proc plan seed=12345; factors a=2 ordered; factors b=2 ordered; factors c=2 ordered; treatments t=2 cyclic; run;
title "P3R seed=12345"; proc plan seed=12345; factors a=2; factors b=3; factors c=2; treatments t=2 random; run;
title "Z1 seed=12345"; proc plan seed=12345; factors a=3; output out=z1 zz random; run; proc print data=z1; run;
title "Z2 seed=12345"; proc plan seed=12345; factors a=3; output out=z2 zz random a random; run; proc print data=z2; run;
title "S1 seed=12345"; proc plan seed=12345; factors b=3; treatments t=2 cyclic; output out=s1 t random b random; run;
title "S2 seed=12345"; proc plan seed=12345; factors b=3; treatments t=2 random; output out=s2 t random; run;
title "S3 seed=12345"; proc plan seed=12345; factors b=3; treatments t=2 random; output out=s3 b ordered; run;
title "S4 seed=12345"; proc plan seed=12345; factors x=3; run; factors b=3; treatments t=2 random; output out=s4; run; quit;
title "S5 seed=12345"; proc plan seed=12345; factors b=3; treatments t=2 random; run; factors y=3; output out=s5 y random; run; quit; proc print data=s5; run;
title "S6 seed=12345"; proc plan seed=12345; factors b=2 of 4; treatments t=1 random; output out=s6 b random; run;
title "L1 seed=777"; proc plan seed=777; factors a=2; factors b=3; treatments t=2 random; output out=l1 b random; run;
title "L1A seed=777"; proc plan seed=777; factors a=2; factors b=3; treatments t=2 random; output out=l1a a random; run;
title "L1O seed=777"; proc plan seed=777; factors a=2; factors b=3; treatments t=2 random; output out=l1o; run;
title "L3 seed=777"; proc plan seed=777; factors a=2; factors b=3; factors c=2; treatments t=2 random; output out=l3 c random t random; run; proc print data=l3; run;
title "L5 seed=777"; proc plan seed=777; factors x=3; run; factors a=2; factors b=3; treatments t=2 random; output out=l5 b random; run; quit;
title "L6 seed=777"; proc plan seed=777; factors b=3; treatments t=2 random; output out=l6 b random; run;
title "L7 seed=777"; proc plan seed=777; factors x=3; run; factors b=3; treatments t=2 cyclic; output out=l7 b random; run; quit;
title "P4 seed=777"; proc plan seed=777; factors a=2 ordered; factors b=2 ordered; factors c=2 ordered; factors d=2 ordered; treatments t=2 cyclic; run;
title "P3 seed=777"; proc plan seed=777; factors a=2 ordered; factors b=2 ordered; factors c=2 ordered; treatments t=2 cyclic; run;
title "P3R seed=777"; proc plan seed=777; factors a=2; factors b=3; factors c=2; treatments t=2 random; run;
title "Z1 seed=777"; proc plan seed=777; factors a=3; output out=z1 zz random; run; proc print data=z1; run;
title "Z2 seed=777"; proc plan seed=777; factors a=3; output out=z2 zz random a random; run; proc print data=z2; run;
title "S1 seed=777"; proc plan seed=777; factors b=3; treatments t=2 cyclic; output out=s1 t random b random; run;
title "S2 seed=777"; proc plan seed=777; factors b=3; treatments t=2 random; output out=s2 t random; run;
title "S3 seed=777"; proc plan seed=777; factors b=3; treatments t=2 random; output out=s3 b ordered; run;
title "S4 seed=777"; proc plan seed=777; factors x=3; run; factors b=3; treatments t=2 random; output out=s4; run; quit;
title "S5 seed=777"; proc plan seed=777; factors b=3; treatments t=2 random; run; factors y=3; output out=s5 y random; run; quit; proc print data=s5; run;
title "S6 seed=777"; proc plan seed=777; factors b=2 of 4; treatments t=1 random; output out=s6 b random; run;
quit;
