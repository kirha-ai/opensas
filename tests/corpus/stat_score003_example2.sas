/* STAT-SCORE-003: Example 109.2 (Regression Parameter Estimates, PDF
   pp.8917-8921) with the published 12-row Fitness subset and the Fitness2
   rows 13-16. PROC REG runs NOPRINT (its listing, Output 109.2.1, belongs to
   the REG tickets). Outputs 109.2.2 (OUTEST=), 109.2.3 (predicted, VAR =
   regressors), 109.2.4 (negative residuals, VAR with Oxygen) and 109.2.6
   (Fitness2, NOSTD PREDICT) match the guide at its printed precision; the
   final RESIDUAL listing is the sign-reversed 109.2.4 (p.8911). The whole
   listing is token-identical to a SAS 9.4 run of this program. */
options nodate nonumber nocenter linesize=120 pagesize=max;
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
proc reg data=Fitness outest=RegOut noprint;
   OxyHat: model Oxygen=Age Weight RunTime RunPulse RestPulse;
run;
proc print data=RegOut;
   title 'Regression Scoring Example';
   title2 'OUTEST= Data Set from PROC REG';
run;
proc score data=Fitness score=RegOut out=RScoreP type=parms;
   var Age Weight RunTime RunPulse RestPulse;
run;
proc print data=RScoreP;
   title2 'Predicted Scores for Regression';
run;
proc score data=Fitness score=RegOut out=RScoreR type=parms;
   var Oxygen Age Weight RunTime RunPulse RestPulse;
run;
proc print data=RScoreR;
   title2 'Negative Residual Scores for Regression';
run;
data Fitness2;
   input Age Weight Oxygen RunTime RestPulse RunPulse;
   datalines;
45 66.45 44.754 11.12 51 176
47 79.15 47.273 10.60 47 162
54 83.12 51.855 10.33 50 166
49 81.42 49.156 8.95 44 180
;
proc score data=Fitness2 score=RegOut out=NewPred type=parms nostd predict;
   var Oxygen Age Weight RunTime RunPulse RestPulse;
run;
proc print data=NewPred;
   title2 'Predicted Scores for Regression';
   title3 'for Additional Data from FITNESS2';
run;
proc score data=Fitness score=RegOut out=RScoreRR type=parms residual;
   var Oxygen Age Weight RunTime RunPulse RestPulse;
run;
proc print data=RScoreRR;
   title2 'Positive Residual Scores for Regression';
   title3;
run;
