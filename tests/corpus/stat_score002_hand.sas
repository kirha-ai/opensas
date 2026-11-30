/* STAT-SCORE-002: small cases with an independent hand calculation.
   (1) PROC FACTOR -> PROC SCORE, x = 1 2 3 4, y = 1 3 2 4: means 2.5, STD
   sqrt(5/3), r = (4/3)/(5/3) = 0.8, eigenvalues 1.8 / 0.2 (one factor by
   MINEIGEN=1), pattern sqrt(0.9) = 0.94868, scoring coefficient
   sqrt(0.9)/1.8 = 1/sqrt(3.6) = 0.52705. Scores = (zx + zy)/sqrt(3.6):
   obs 1 -3/sqrt(5/3)/sqrt(3.6) = -sqrt(1.5) = -1.22474487, obs 2 and 3
   0, obs 4 +1.22474487. Rounded to 1E-10 before printing because SAS
   leaves obs 3 at a tiny negative (-0.00000000 in 12.8).
   (2) A hand-built coefficient set: MEAN 2 3, STD 1 2, SCORE f = 0.5 0.25:
   (1,2) -> -0.5 - 0.125 = -0.625; (3,5) -> 0.5 + 0.25 = 0.75;
   (4,4) -> 1 + 0.125 = 1.125.
   (3) PROC REG OUTEST= -> PROC SCORE TYPE=PARMS: y = 2 3 5 4 6 on
   x = 1..5: Sxy = 9, Sxx = 10, slope 0.9, intercept 4 - 2.7 = 1.3;
   predictions 2.2 3.1 4.0 4.9 5.8, residuals (RESIDUAL) -0.2 -0.1 1.0
   -0.9 0.2, Root MSE sqrt(1.9/3) = 0.79582. Cases (1) and (3) also equal
   a SAS 9.4 run of the same steps (before the rounding step).
   (4) The guide's own computation (p.8906) with the printed, rounded
   Figure 109.1 rows (MEAN 55.525 52.325 50.350, STD 12.949 12.356 12.239,
   SCORE 0.390 0.378 0.347) on the first two Schools rows:
   (52-55.525)/12.949*0.390 + (55-52.325)/12.356*0.378
   + (45-50.350)/12.239*0.347 = -0.176015 and (42,49,40) -> -0.802511
   (the guide's -0.17604 / -0.80294 use the unrounded coefficients). */
options nodate nonumber nocenter linesize=120 pagesize=max;
title 'Hand factor';
data H; input x y @@; datalines;
1 1 2 3 3 2 4 4
;
proc factor data=H score outstat=HS noprint; var x y; run;
proc score data=H score=HS out=HO; var x y; run;
proc print data=HS; run;
data HO; set HO; Factor1 = round(Factor1, 1e-10); run;
proc print data=HO; format Factor1 12.8; run;
title 'Hand coefficients';
data D; input x y @@; datalines;
1 2 3 5 4 4
;
data C; input _type_ $ _name_ $ x y; datalines;
MEAN . 2 3
STD . 1 2
SCORE f 0.5 0.25
;
proc score data=D score=C out=DO; var x y; run;
proc print data=DO; run;
title 'REG outest';
data R; input x y @@; datalines;
1 2 2 3 3 5 4 4 5 6
;
proc reg data=R outest=RE noprint; model y = x; run; quit;
proc print data=RE; run;
proc score data=R score=RE out=RO type=parms; var x; run;
proc print data=RO; run;
proc score data=R score=RE out=RR type=parms residual; var x y; run;
proc print data=RR; run;
title 'Figure 109.1 rows';
data S2; input Type $ English Math Biology; datalines;
p 52 55 45
p 42 49 40
;
data F1; input _TYPE_ $ _NAME_ $ English Math Biology; datalines;
MEAN . 55.525 52.325 50.350
STD . 12.949 12.356 12.239
SCORE Factor1 0.390 0.378 0.347
;
proc score data=S2 score=F1 out=N2; var English Math Biology; id Type; run;
proc print data=N2; format Factor1 10.6; run;
