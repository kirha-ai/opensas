options nodate nonumber nocenter linesize=160 pagesize=max validvarname=v7;
ods listing; ods graphics off; title;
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
data N; set Fitness1; rename Oxygen=base_val RunTime=a_b RunPulse=ab_cdefg; run;
title 'NAMES base_val a_b ab_cdefg'; proc mi data=N seed=1 simple nimpute=0; em itprint; var base_val a_b ab_cdefg; run;
data N; set Fitness1; rename Oxygen=base_value RunTime=chg_from_bl RunPulse=x_y_z_w_v_u_t; run;
title 'NAMES base_value chg_from_bl x_y_z_w_v_u_t'; proc mi data=N seed=1 simple nimpute=0; em itprint; var base_value chg_from_bl x_y_z_w_v_u_t; run;
data N; set Fitness1; rename Oxygen=BaseVal_X RunTime=OxygenUptake RunPulse=runTimeMinutes; run;
title 'NAMES BaseVal_X OxygenUptake runTimeMinutes'; proc mi data=N seed=1 simple nimpute=0; em itprint; var BaseVal_X OxygenUptake runTimeMinutes; run;
data N; set Fitness1; rename Oxygen=oxygen_uptake_rate_at_rest_mlkg RunTime=RunPulseRateAtRestBeatsPerMinute RunPulse=aVeryLongLowercaseNameWithCaps; run;
title 'NAMES oxygen_uptake_rate_at_rest_mlkg RunPulseRateAtRestBeatsPerMinute aVeryLongLowercaseNameWithCaps'; proc mi data=N seed=1 simple nimpute=0; em itprint; var oxygen_uptake_rate_at_rest_mlkg RunPulseRateAtRestBeatsPerMinute aVeryLongLowercaseNameWithCaps; run;
data N; set Fitness1; rename Oxygen=abcdefghijkl_mn RunTime=ab_c RunPulse=a_bcdefghijklmnopq; run;
title 'NAMES abcdefghijkl_mn ab_c a_bcdefghijklmnopq'; proc mi data=N seed=1 simple nimpute=0; em itprint; var abcdefghijkl_mn ab_c a_bcdefghijklmnopq; run;
data N; set Fitness1; rename Oxygen=OXYGEN RunTime=RUNTIMEMIN RunPulse=RUN_PULSE; run;
title 'NAMES OXYGEN RUNTIMEMIN RUN_PULSE'; proc mi data=N seed=1 simple nimpute=0; em itprint; var OXYGEN RUNTIMEMIN RUN_PULSE; run;
data N; set Fitness1; rename Oxygen=Base_Val RunTime=_x RunPulse=x_; run;
title 'NAMES Base_Val _x x_'; proc mi data=N seed=1 simple nimpute=0; em itprint; var Base_Val _x x_; run;
data N; set Fitness1; rename Oxygen=aB RunTime=abcdeFgh RunPulse=abcdefgHi; run;
title 'NAMES aB abcdeFgh abcdefgHi'; proc mi data=N seed=1 simple nimpute=0; em itprint; var aB abcdeFgh abcdefgHi; run;
data N; set Fitness1; rename Oxygen=ab__cd RunTime=A_B_C_D RunPulse=abc_defg_hij; run;
title 'NAMES ab__cd A_B_C_D abc_defg_hij'; proc mi data=N seed=1 simple nimpute=0; em itprint; var ab__cd A_B_C_D abc_defg_hij; run;
data L; set Fitness1; label Oxygen='Oxygen uptake' RunTime='Run time' RunPulse='Pulse'; run;
title 'LABELS'; proc mi data=L seed=1 simple nimpute=0; em itprint; var Oxygen RunTime RunPulse; run;
data B; set Fitness1; g=1; output; g=2; Oxygen=Oxygen*1e5; output; run; proc sort data=B; by g; run;
title 'BYMAG'; proc mi data=B seed=1 simple nimpute=0; by g; em itprint; var Oxygen RunTime RunPulse; run;
data Z; set Fitness1; w=mod(_n_,5)-2; if Oxygen=. then w=.; c=7; if RunTime=. then c=.; run;
title 'ZEROMEAN'; proc mi data=Z seed=1 simple nimpute=0; em itprint; var w RunTime RunPulse; run;
title 'CONST'; proc mi data=Z seed=1 simple nimpute=0; em itprint; var Oxygen c RunPulse; run;
