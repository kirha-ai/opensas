/* STAT-PLAN-004: TREATMENTS, Using PROC PLAN Interactively and Specifying
 * Factor Structures. Interactive RUN groups (Figure 93.2 exactly as printed:
 * the second group restarts from SEED= because its plan has treatments;
 * groups without treatments continue the stream; QUIT and a following DATA
 * step execute statements still waiting for RUN; a TREATMENTS-only group
 * produces nothing and its treatments wait for the next FACTORS), TREATMENTS
 * before FACTORS, TREATMENTS attachment to several plans of one group (a
 * later plan without its own TREATMENTS has none), PERM/COMB treatments with
 * m above the lowest plot factor's m (one continuing stream of selections),
 * CYCLIC treatments with m above it, the Graeco-Latin square of Figure 93.5
 * and the Table 93.2 / randomized complete block examples. Expected listing:
 * SAS 9.4 (SAS/STAT 15.4) runs of these exact statements.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title "Q01 fig93.2 as printed";
proc plan seed=27371;
   factors Replicate=3 ordered Drug=4;
run;
   factors Replicate=3 ordered Drug=4;
   treatments Treatment=4;
run;
title "Q02 two random groups";
proc plan seed=12345;
   factors a=3 b=2;
run;
   factors a=3 b=2;
run;
   factors c=4;
run;
quit;
title "Q03 treatments only group";
proc plan seed=1;
   factors a=3 ordered b=3 ordered;
run;
   treatments t=3 cyclic;
run;
quit;
title "Q05 treatments before factors";
proc plan seed=1; treatments t=3; factors a=3; run;
title "Q06 later plan no treatments";
proc plan seed=1; factors a=2 ordered; treatments t=2 cyclic; factors b=3 ordered; run;
title "Q07 treatments after second factors";
proc plan seed=1; factors a=2 ordered; factors b=3 ordered; treatments t=3 cyclic; run;
title "Q08 trt carries into later group";
proc plan seed=1; factors a=2 ordered; treatments t=2 cyclic; run; factors b=2 ordered; run; quit;
title "Q09 perm 3 of 4 under b=2";
proc plan seed=5; factors a=4 ordered b=2; treatments u=3 of 4 perm; run;
title "Q10 comb 3 of 5 under b=2";
proc plan seed=5; factors a=4 ordered b=2; treatments u=3 of 5 comb; run;
title "Q11 perm 3 under b=2 ordered, nested";
proc plan seed=5; factors a=2 ordered c=2 ordered b=2 ordered; treatments u=3 perm v=4 comb; run;
title "Q12 cyclic m above mlow";
proc plan seed=5; factors a=3 ordered b=2 ordered; treatments u=3 cyclic v=4 of 6 cyclic (1 3 5 6) 2; run;
title "Q13 graeco latin";
proc plan seed=1; factors r=3 ordered c=3 ordered; treatments a=3 cyclic b=3 cyclic 2; run;
title "Q14 table 93.2";
proc plan seed=1; factors c=6 ordered t=4 of 30 cyclic (2 10 15 18) 2; run;
title "Q15 rcbd";
proc plan ordered seed=78390; factors blocks=3 cell=5; treatments t=5 random; run;
title "Q17 quit executes held statements";
proc plan seed=7; factors a=3; run; factors b=3; quit;
title "Q18 treatments do not carry into a later group";
proc plan seed=9; factors a=2 ordered b=2; treatments t=3 of 3 perm; run; factors a=2 ordered b=2; run; quit;
title "R01 restart with cyclic trt in 2nd group";
proc plan seed=12345; factors a=3 b=2; run; factors a=3 b=2; treatments t=2 cyclic; run; quit;
title "R02 random trt in 2nd group";
proc plan seed=12345; factors a=3 b=2; run; factors a=3 b=2; treatments t=2; run; quit;
title "R03 trt in both groups";
proc plan seed=12345; factors a=3 b=2; treatments t=2 cyclic; run; factors a=3 b=2; treatments t=2 cyclic; run; quit;
title "R04 trt in third group";
proc plan seed=12345; factors a=3 b=2; run; factors a=3 b=2; run; factors c=3; treatments t=3 cyclic; run; quit;
title "R05 single group two factors second has trt";
proc plan seed=12345; factors a=3 b=2; factors a=3 b=2; treatments t=2 cyclic; run;
title "R06 two trts";
proc plan seed=1; factors a=2 ordered; treatments t=2 cyclic; factors b=2 ordered; treatments u=3 cyclic; run;
title "R08 later plan same m";
proc plan seed=1; factors a=2 ordered; treatments t=2 cyclic; factors b=2 ordered; run;
title "R09 trt before factors, two factors";
proc plan seed=1; treatments t=3 cyclic; factors a=3 ordered; factors b=3 ordered; run;
title "R10 trt only group after trt group";
proc plan seed=1; factors a=3 ordered; treatments t=3 cyclic; run; treatments u=3 cyclic 2; run; factors b=3 ordered; run; quit;
title "R11 restart with a cyclic treatment";
proc plan seed=27371; factors Drug=4; run; factors Drug=4; treatments T=4 cyclic; run; quit;
title "R12 later group without treatments continues";
proc plan seed=27371; factors Drug=4; treatments T=4; run; factors Drug=4; run; quit;
title "R15 two groups random trt";
proc plan seed=27371; factors Drug=4; treatments T=4; run; factors Drug=4; treatments T=4; run; quit;
title "S01 plan after a treatment plan continues";
proc plan seed=27371; factors Drug=4; treatments T=4; factors Drug=4; run;
title "S02 consecutive treatments replace";
proc plan seed=1; factors a=2 ordered; factors b=2 ordered; treatments t=2 cyclic; treatments u=3 cyclic; run;
title "S05 stream after a restarted group";
proc plan seed=12345; factors a=4; run; factors a=3; treatments t=3 cyclic; run; factors c=4; run; quit;
title "S07 data step executes held statements";
proc plan seed=7; factors a=3; run; factors b=3;
data _null_; run;
