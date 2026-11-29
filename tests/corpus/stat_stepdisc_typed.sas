/* expect-rc: 1
 * STAT-STEPDISC-001 close-out 2: expected listing = SAS 9.4 output of this
 * program (batched runs, 2026-11-29), minus the blank line SAS writes before
 * each procedure's first page (opensas convention).
 * T1: TYPE=CSSCP without VAR (numeric variables). T2: FREQ with TYPE=CSSCP
 *     (WARNING, ignored). T4: TYPE=CSSCP with BY (per group). T5: TYPE=SSCP
 *     without VAR (Intercept left out). T6/T7: FREQ/WEIGHT without VAR (the
 *     FREQ/WEIGHT variable is not analysed).
 * I4: an N row with unequal values (WARNING; the first variable's N is used).
 * M1/M2: SLE=0.5 SLS=0.1: the just-entered variable is removed; when it
 *     would enter again the removal page ends "No further steps are
 *     possible." (M1), or the model is empty (M2).
 * O1-O5: a CLASS level with one observation together with an excluded
 *     observation, BY, FREQ, WEIGHT; FREQ=2 on that observation (O5) gives
 *     only the first WARNING.
 * Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data nums; input g y1 y2 @@; datalines;
1 1 2 1 2 3 1 3 3 1 2 1 2 5 4 2 6 6 2 5 5 2 7 4 3 9 1 3 8 2 3 9 3 3 10 2
;
data c1(type=csscp);
  input g _type_ $ _name_ $ y1 y2;
  datalines;
1 CSSCP y1 2 1
1 CSSCP y2 1 2.75
1 MEAN . 2 2.25
1 N . 4 4
2 CSSCP y1 2.75 -0.25
2 CSSCP y2 -0.25 2.75
2 MEAN . 5.75 4.75
2 N . 4 4
3 CSSCP y1 2 0
3 CSSCP y2 0 2
3 MEAN . 9 2
3 N . 4 4
;
data c1f(type=csscp); set c1; f = 2; w = 3; run;
title 'T1'; proc stepdisc data=c1; class g; run;
title 'T2'; proc stepdisc data=c1f; class g; freq f; var y1 y2; run;
data c1b(type=csscp); set c1(in=a) c1(in=b where=(g ne 3)); bb = 1 + b; run;
proc sort data=c1b; by bb; run;
title 'T4'; proc stepdisc data=c1b; by bb; class g; var y1 y2; run;
data c6(type=sscp);
  length g 8 _type_ $ 8 _name_ $ 32;
  input g _type_ $ _name_ $ Intercept y2 y1;
  datalines;
1 SSCP Intercept 4 9 8
1 SSCP y2 9 23 19
1 SSCP y1 8 19 18
1 N . 4 4 4
2 SSCP Intercept 4 19 23
2 SSCP y2 19 93 109
2 SSCP y1 23 109 135
2 N . 4 4 4
3 SSCP Intercept 4 8 36
3 SSCP y2 8 18 72
3 SSCP y1 36 72 326
3 N . 4 4 4
;
title 'T5'; proc stepdisc data=c6; class g; run;
data cf(type=csscp); set c1; f = 4; if _type_ = 'N' then f = 9; run;
data cw(type=csscp); set c1; w = 4; if _type_ = 'N' then w = 9; run;
title 'T6'; proc stepdisc data=cf; class g; freq f; run;
title 'T7'; proc stepdisc data=cw; class g; weight w; run;
data i4(type=csscp); set c1; if g = 2 and _type_ = 'N' then y2 = 5; run;
title 'I4'; proc stepdisc data=i4; class g; var y1 y2; run;
data m1; input g y1 y2 @@; datalines;
1 1 1 1 2 2 1 3 1 1 4 2 2 2 8 2 3 9 2 4 8 2 5 9
;
title 'M1'; proc stepdisc data=m1 sle=0.5 sls=0.1; class g; var y2 y1; run;
title 'M2'; proc stepdisc data=m1 sle=0.5 sls=0.1; class g; var y1; run;
data one; set nums end=e; output; if e then do; g=4; y1=4; y2=4; output; end; run;
data o1; set one; if _n_ = 2 then y1 = .; run;
title 'O1'; proc stepdisc data=o1; class g; var y1 y2; run;
data o2; set one; bb = 1; output; if g ne 4 then do; bb = 2; output; end; run;
proc sort data=o2; by bb; run;
title 'O2'; proc stepdisc data=o2; by bb; class g; var y1 y2; run;
data o3; set one; f = 1; if _n_ = 3 then f = 2; w = 1; if g = 4 then w = 2.5; run;
title 'O3'; proc stepdisc data=o3; class g; freq f; var y1 y2; run;
title 'O4'; proc stepdisc data=o3; class g; weight w; var y1 y2; run;
data o5; set one; f = 1; if g = 4 then f = 2; run;
title 'O5'; proc stepdisc data=o5; class g; freq f; var y1 y2; run;
