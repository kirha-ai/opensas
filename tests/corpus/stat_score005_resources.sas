/* STAT-SCORE-005: PROC SCORE "Computational Resources" (SAS/STAT 15.4
   ch.109, PDF p.8912). The section documents no option, only memory and
   time approximations; opensas reports no resource figures and this fixture
   claims no timing or memory measurement. It checks that results stay
   equivalent under the global execution-mode system options THREADS,
   NOTHREADS and CPUCOUNT= (accepted by SAS 9.4 with unchanged results;
   PROC SCORE has no threaded mode) and against an independent DATA step
   evaluation of the documented linear combinations.
   Data: the published 12-observation Fitness subset of the chapter and its
   constructed coefficients (Example 109.3 / Getting Started shape).
   Expected: the score values of the SAS 9.4 reference listing of this
   program shape (AGE_WGT = Age - Weight, RUN_RST = RunPulse - RestPulse,
   TOTAL = sum of the five variables); the hand comparison tolerance 1e-9
   bounds double rounding of five sums of values below 400 with at most
   three decimals (error < 1e-12). Mode-to-mode results must be identical. */
options nosyntaxcheck nocenter nodate nonumber;
title;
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
input _type_ $ _name_ $ Age Weight RunTime RunPulse RestPulse;
datalines;
SCORE AGE_WGT 1 -1 0 0 0
SCORE RUN_RST 0 0 0 1 -1
SCORE TOTAL 1 1 1 1 1
;
options threads cpucount=2;
proc score data=Fitness score=A out=B1;
var Age Weight RunTime RunPulse RestPulse;
run;
options nothreads;
proc score data=Fitness score=A out=B2;
var Age Weight RunTime RunPulse RestPulse;
run;
options cpucount=1;
proc score data=Fitness score=A out=B3;
var Age Weight RunTime RunPulse RestPulse;
run;
data _null_;
file print;
set B1 end=last;
set B2(keep=AGE_WGT RUN_RST TOTAL rename=(AGE_WGT=a2 RUN_RST=r2 TOTAL=t2));
set B3(keep=AGE_WGT RUN_RST TOTAL rename=(AGE_WGT=a3 RUN_RST=r3 TOTAL=t3));
retain hand 0 mode 0;
if abs(AGE_WGT - (Age - Weight)) > 1e-9 then hand + 1;
if abs(RUN_RST - (RunPulse - RestPulse)) > 1e-9 then hand + 1;
if abs(TOTAL - (Age + Weight + RunTime + RunPulse + RestPulse)) > 1e-9 then hand + 1;
if a2 ne AGE_WGT or r2 ne RUN_RST or t2 ne TOTAL then mode + 1;
if a3 ne AGE_WGT or r3 ne RUN_RST or t3 ne TOTAL then mode + 1;
put _n_ 3. AGE_WGT 9.2 RUN_RST 6. TOTAL 9.2;
if last then put 'hand_mismatches=' hand 'mode_differences=' mode;
run;
