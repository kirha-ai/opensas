/* STAT-SCORE-003: PROC SCORE with PROC REG OUTEST= coefficients (p.8911).
   Invented data h: x = 1 2 3 4, z = 0 1 0 1, y = 2 4 5 . ; REG uses the 3
   complete rows: Sxy = 3, Sxx = 2 -> slope 1.5, intercept 11/3 - 3 = 2/3,
   SSE = 1/6 on 1 df, Root MSE sqrt(1/6) = 0.40825.
   (1) VAR x: predictions 2/3 + 1.5x = 2.16667 3.66667 5.16667 6.66667.
   COVOUT adds _NAME_; with _NAME_ and _MODEL_ the score is named from
   _MODEL_ (WARNING). (2) DATA= Intercept (10) not in VAR: carried only,
   the OUTEST= Intercept is the constant. (3) Intercept in VAR: an ordinary
   variable 2/3*10 + 1.5x = 8.16667 ... 12.6667. (4) NOINT: no Intercept,
   slope Sxy/Sxx about 0 = 25/14 = 1.78571. (5) Two labelled models: z
   absent from model a -> missing coefficient = 0; model b (x z) on 3 rows
   fits exactly (y = 0.5 + 1.5x + 0.5z). (6) Missing Intercept coefficient
   = 0: 1.5x. (7) VAR y x: PREDICT gives the predictions (also for the
   missing y); default = PREDICT - ACTUAL = 0.16667 -0.33333 0.16667 .;
   RESIDUAL reverses. (8) rows of another _TYPE_ (an OUTSEB-shaped SEB row) are ignored by TYPE=PARMS.
   (9) Default VAR with Intercept on DATA= (OUTEST= without _RMSE_):
   2/3*10 + 1.5x - y = 6.16667 5.66667 6.16667 . (10) MEAN/STD rows with an
   Intercept constant: 5 + 2(x-2)/2 = 4 5 6 7; Intercept in VAR is
   standardized: 5(10-100)/100 + (x-2) = -5.5 -4.5 -3.5 -2.5.
   Every listing below is token-identical to a SAS 9.4 run of this program. */
options nodate nonumber nocenter linesize=120 pagesize=max;
title;
data h; input x z y; datalines;
1 0 2
2 1 4
3 0 5
4 1 .
;
data hi; set h; Intercept=10; run;
proc reg data=h outest=e noprint; m1: model y=x; run;
proc reg data=h outest=ec covout noprint; m2: model y=x; run;
proc print data=ec; title 'C1 COVOUT outest'; run;
proc score data=h score=ec out=o1 type=parms; var x; run;
proc print data=o1; title 'C1 both _NAME_ and _MODEL_'; run;
data c3; length _type_ _name_ _model_ $8; input _type_ _name_ _model_ x; datalines;
SCORE NM1 MD1 2
SCORE NM2 . 3
;
proc score data=h score=c3 out=o1b; var x; run;
proc print data=o1b; title 'C1b _MODEL_ names, blank skipped'; run;
proc score data=hi score=e out=o2 type=parms; var x; run;
proc print data=o2; title 'C2 Intercept on DATA='; run;
proc score data=hi score=e out=o3 type=parms; var Intercept x; run;
proc print data=o3; title 'C3 Intercept in VAR'; run;
proc reg data=h outest=en noprint; model y=x / noint; run;
proc score data=h score=en out=o4 type=parms; var x; run;
proc print data=o4; title 'C4 NOINT'; run;
proc reg data=h outest=e5 noprint; a: model y=x; b: model y=x z; run;
proc score data=h score=e5 out=o5 type=parms; var x z; run;
proc print data=o5; title 'C5 two models'; run;
data e6; set e; Intercept=.; run;
proc score data=h score=e6 out=o6 type=parms; var x; run;
proc print data=o6; title 'C6 missing Intercept coefficient'; run;
proc score data=h score=e out=o7 type=parms predict; var y x; run;
proc score data=h score=e out=o7n type=parms; var y x; run;
proc score data=h score=e out=o7r type=parms residual; var y x; run;
data o7all; merge o7(rename=(m1=pred)) o7n(rename=(m1=negres)) o7r(rename=(m1=res)); run;
proc print data=o7all; title 'C7 PREDICT, default, RESIDUAL'; run;
data et; set e; output; _type_='SEB'; Intercept=0.62361; x=0.28868; output; run;
proc score data=h score=et out=o8 type=parms; var x; run;
proc print data=o8; title 'C8 OUTSEB rows ignored'; run;
data e9; set e; drop _RMSE_; run;
proc score data=hi score=e9 out=o9 type=parms; run;
proc print data=o9; title 'C9 default VAR'; run;
data c10; length _type_ _name_ $8; input _type_ _name_ Intercept x; datalines;
MEAN . 100 2
STD . 100 2
SCORE S1 5 2
;
proc score data=h score=c10 out=o10; var x; run;
proc score data=hi score=c10 out=o10b; var Intercept x; run;
data o10all; merge o10 o10b(rename=(S1=S1b)); run;
proc print data=o10all; title 'C10 standardization'; run;
