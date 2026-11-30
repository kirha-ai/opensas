/* STAT-MI-001: PROC MI display of values outside 1 <= |x| < 1000 (group
 * means, univariate statistics, EM estimates, iteration history), exact
 * zeros, BY groups of different magnitude, and unsplit / case-split column
 * headings of names with '_' (up to 9 characters) or one case boundary (up
 * to 12 characters). Data: the Fitness1 sample published in the SAS/STAT
 * 15.4 guide, chapter 82, scaled and renamed. Expected listing: SAS 9.4
 * output of this program (run 2026-11-29).
 */
options nodate nonumber linesize=160 pagesize=max;
data Fitness1;
input Oxygen RunTime RunPulse @@;
datalines;
44.609 11.37 178 45.313 10.07 185
54.297 8.65 156 59.571 . .
49.874 9.22 . 44.811 11.63 176
. 11.95 176 . 10.85 .
39.442 13.08 174 60.055 8.63 170
50.541 . . 37.388 14.03 186
44.754 11.12 176 47.273 . .
51.855 10.33 166 49.156 8.95 180
40.836 10.95 168 46.672 10.00 .
46.774 10.25 . 50.388 10.08 168
39.407 12.63 174 46.080 11.17 156
45.441 9.63 164 . 8.92 .
45.118 11.08 . 39.203 12.88 168
45.790 10.47 186 50.545 9.93 148
48.673 9.40 186 47.920 11.50 170
47.467 10.50 170
;
run;
data S; set Fitness1; x1=Oxygen*1e-9; x2=RunTime; x3=-RunPulse*1e-9; keep x1-x3; run;
title; proc mi data=S seed=1 simple nimpute=0; em itprint; var x1 x2 x3; run;
data S; set Fitness1; x1=Oxygen*1e-4; x2=RunTime; x3=-RunPulse*1e-4; keep x1-x3; run;
title; proc mi data=S seed=1 simple nimpute=0; em itprint; var x1 x2 x3; run;
data S; set Fitness1; x1=Oxygen*0.01; x2=RunTime; x3=-RunPulse*0.01; keep x1-x3; run;
title; proc mi data=S seed=1 simple nimpute=0; em itprint; var x1 x2 x3; run;
data S; set Fitness1; x1=Oxygen*20; x2=RunTime; x3=-RunPulse*20; keep x1-x3; run;
title; proc mi data=S seed=1 simple nimpute=0; em itprint; var x1 x2 x3; run;
data S; set Fitness1; x1=Oxygen*1000; x2=RunTime; x3=-RunPulse*1000; keep x1-x3; run;
title; proc mi data=S seed=1 simple nimpute=0; em itprint; var x1 x2 x3; run;
data S; set Fitness1; x1=Oxygen*1e4; x2=RunTime; x3=-RunPulse*1e4; keep x1-x3; run;
title; proc mi data=S seed=1 simple nimpute=0; em itprint; var x1 x2 x3; run;
data S; set Fitness1; x1=Oxygen*1e6; x2=RunTime; x3=-RunPulse*1e6; keep x1-x3; run;
title; proc mi data=S seed=1 simple nimpute=0; em itprint; var x1 x2 x3; run;
data S; set Fitness1; x1=Oxygen*1e12; x2=RunTime; x3=-RunPulse*1e12; keep x1-x3; run;
title; proc mi data=S seed=1 simple nimpute=0; em itprint; var x1 x2 x3; run;
data S; set Fitness1; x1=Oxygen*-2e-5; x2=RunTime; x3=-RunPulse*-2e-5; keep x1-x3; run;
title; proc mi data=S seed=1 simple nimpute=0; em itprint; var x1 x2 x3; run;
data B; set Fitness1; g=1; output; g=2; Oxygen=Oxygen*1e5; output; run;
proc sort data=B; by g; run;
title; proc mi data=B seed=1 simple nimpute=0; by g; em itprint; var Oxygen RunTime RunPulse; run;
data Z; set Fitness1; z=.; if Oxygen ne . then do; k+1; z=2*mod(k,2)-1; end; u=RunTime-8.63; drop k; run;
title; proc mi data=Z seed=1 simple nimpute=0; em itprint; var z u RunPulse; run;
data N; set Fitness1; rename Oxygen=base_val RunTime=a_b RunPulse=ab_cdefg; run;
title; proc mi data=N seed=1 simple nimpute=0; em itprint; var base_val a_b ab_cdefg; run;
data N; set Fitness1; rename Oxygen=base_valu RunTime=aval_chg1 RunPulse=a_b_c_d_e; run;
title; proc mi data=N seed=1 simple nimpute=0; em itprint; var base_valu aval_chg1 a_b_c_d_e; run;
data N; set Fitness1; rename Oxygen=BaseValue RunTime=visitNumber RunPulse=chg_bl; run;
title; proc mi data=N seed=1 simple nimpute=0; em itprint; var BaseValue visitNumber chg_bl; run;
data N; set Fitness1; rename Oxygen=baseValue1 RunTime=x_Y RunPulse=abcdefghiJk; run;
title; proc mi data=N seed=1 simple nimpute=0; em itprint; var baseValue1 x_Y abcdefghiJk; run;
data N; set Fitness1; rename Oxygen=Base_Val RunTime=RUN_PULSE RunPulse=A_B_C_D; run;
title; proc mi data=N seed=1 simple nimpute=0; em itprint; var Base_Val RUN_PULSE A_B_C_D; run;
