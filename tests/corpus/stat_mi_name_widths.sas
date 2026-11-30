/* STAT-MI-001: PROC MI listing column widths for analysis variable names of
 * 1 to 32 characters (SIMPLE, EM ITPRINT). Data: the Fitness1 sample
 * published in the SAS/STAT 15.4 guide, chapter 82, with renamed variables.
 * Expected listing: SAS 9.4 output of these steps (batched runs 2026-11-29).
 */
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
data A; set Fitness1; rename Oxygen=a RunTime=bb RunPulse=ccc; run;
title; proc mi data=A seed=1 simple nimpute=0; em itprint; var a bb ccc; run;
data D; set Fitness1; rename Oxygen=abcdefghijklmnopqrstuvwxyz012345 RunTime=q RunPulse=abcdefghijkl; run;
title; proc mi data=D seed=1 simple nimpute=0; em itprint; var abcdefghijklmnopqrstuvwxyz012345 q abcdefghijkl; run;
data M; set Fitness1; rename Oxygen=abcdefgh RunTime=ab RunPulse=abcdefghi; run;
title; proc mi data=M seed=1 simple nimpute=0; em itprint; var abcdefgh ab abcdefghi; run;
data P; set Fitness1; rename Oxygen=abcdefghijklm RunTime=abcdefghijklmn RunPulse=abcdefghijklmnopq; run;
title; proc mi data=P seed=1 simple nimpute=0; em itprint; var abcdefghijklm abcdefghijklmn abcdefghijklmnopq; run;
data Q; set Fitness1; rename Oxygen=abcdefghijklmnopqrst RunTime=x_y RunPulse=abcdefghijklmnopqrstuvwxy; run;
title; proc mi data=Q seed=1 simple nimpute=0; em itprint; var abcdefghijklmnopqrst x_y abcdefghijklmnopqrstuvwxy; run;
data S; set Fitness1; rename Oxygen=abcdefghijkl1 RunTime=B RunPulse=CC; run;
title; proc mi data=S seed=1 simple nimpute=0; em itprint; var B abcdefghijkl1 CC; run;
data L; set Fitness1; rename Oxygen=abcd RunTime=abcde RunPulse=abcdefg; run;
title; proc mi data=L seed=1 simple nimpute=0; em itprint; var abcd abcde abcdefg; run;
