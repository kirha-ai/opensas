/* STAT-MI-001: input policies settled by SAS 9.4 runs (2026-11-29): the
 * Model Information value column widens to the data set name (up to 32
 * characters); VAR statements accumulate; an empty data set (NOTE: No
 * observations in data set) and a WHERE that selects nothing (NOTE: No
 * observations were selected) print no listing and end with rc 0.
 * Data: the Fitness1 sample published in the SAS/STAT 15.4 guide, chapter 82.
 * Expected listing: SAS 9.4 output of these steps.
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
data abcdefghijklmnopqrstuvwxy; set Fitness1; run;
title; proc mi data=abcdefghijklmnopqrstuvwxy seed=1 nimpute=0; var Oxygen RunTime RunPulse; run;
data U; set Fitness1; Extra=1; run;
title; proc mi data=U seed=1 nimpute=0; var Oxygen; var RunTime; run;
data V; set Fitness1; stop; run;
title; proc mi data=V seed=1 nimpute=0; var Oxygen RunTime RunPulse; run;
title; proc mi data=Fitness1 seed=1 nimpute=0; where Oxygen > 1000; var Oxygen RunTime RunPulse; run;
