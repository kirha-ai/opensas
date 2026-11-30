/* STAT-SCORE-002: SAS/STAT 15.4 ch.109 Example 109.3 (custom scoring
   coefficients), the reference case of this ticket: a hand-built SCORE=
   data set (_TYPE_='SCORE', no MEAN/STD rows, so no standardization) applied
   to the published Fitness rows. Expected: the SAS 9.4 reference listing,
   token for token (only the PROC PRINT spacing is opensas's). Hand check of
   obs 1: AGE_WGT = 44 - 89.47 = -45.47; RUN_RST = 178 - 62 = 116; TOTAL =
   44 + 89.47 + 11.37 + 178 + 62 = 384.84. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data Fitness;
input Age Weight Oxygen RunTime RestPulse RunPulse @@;
datalines;
44 89.47 44.609 11.37 62 178 40 75.07 45.313 10.07 62 185
44 85.84 54.297 8.65 45 156 42 68.15 59.571 8.17 40 166
38 89.02 49.874 9.22 55 178 47 77.45 44.811 11.63 58 176
40 75.98 45.681 11.95 70 176 43 81.19 49.091 10.85 64 162
44 81.42 39.442 13.08 63 174 38 81.87 60.055 8.63 48 170
44 73.03 50.541 10.13 45 168 45 87.66 37.388 14.03 56 186
;

run;

data A;
input _type_ $ _name_ $
Age Weight RunTime RunPulse RestPulse;
datalines;
SCORE AGE_WGT 1 -1 0 0 0
SCORE RUN_RST 0 0 0 1 -1
SCORE TOTAL 1 1 1 1 1
;
proc print data=A;
title 'Constructed Scoring Example';
title2 'Scoring Coefficients';
run;
proc score data=Fitness score=A out=B;
var Age Weight RunTime RunPulse RestPulse;
run;
proc print data=B;
title2 'Scored Data';
run;
