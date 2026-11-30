/* STAT-SCORE-006: feature integration beyond the guide's two-factor
   example: ROTATE=VARIMAX with three retained factors (three factor pairs,
   several Kaiser sweeps) on all six published Fitness variables, the
   rotated scoring coefficients in OUTSTAT= (UNROTATE, TRANSFOR, PATTERN,
   SCORE rows) and PROC SCORE with ID. ROTATE=V is the documented alias.
   Expected: token-identical to a SAS 9.4 / SAS/STAT 15.4 run of this
   program (2026-11-29). */
options nodate nonumber nocenter linesize=120 pagesize=max;
data Fitness;
   input Age Weight Oxygen RunTime RestPulse RunPulse @@;
   Obs = _n_;
   datalines;
44 89.47 44.609 11.37 62 178 40 75.07 45.313 10.07 62 185
44 85.84 54.297 8.65 45 156 42 68.15 59.571 8.17 40 166
38 89.02 49.874 9.22 55 178 47 77.45 44.811 11.63 58 176
40 75.98 45.681 11.95 70 176 43 81.19 49.091 10.85 64 162
44 81.42 39.442 13.08 63 174 38 81.87 60.055 8.63 48 170
44 73.03 50.541 10.13 45 168 45 87.66 37.388 14.03 56 186
;
proc factor data=Fitness outstat=F3 method=prin rotate=v nfactors=3 score;
   var Age Weight Oxygen RunTime RunPulse RestPulse;
   title 'Three-factor varimax';
run;
proc print data=F3;
   format Age Weight Oxygen RunTime RunPulse RestPulse 10.6;
run;
proc score data=Fitness score=F3 out=S3;
   var Age Weight Oxygen RunTime RunPulse RestPulse;
   id Obs;
run;
proc print data=S3;
   format Factor1 Factor2 Factor3 10.6;
run;
