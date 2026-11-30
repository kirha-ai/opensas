/* expect-rc: 1
 * STAT-STEPDISC-001 close-out: expected listing from a batched SAS 9.4 run
 * (2026-11-29), minus the blank line SAS writes before each procedure's first
 * page (opensas convention).
 * A3/A4: MAXSTEP= ends the selection after an entry step ("The number of
 *     steps equals MAXSTEP=k.").
 * A6: an empty input data set gives a NOTE and no listing.
 * A7: a CLASS level with one observation is analysed (two WARNINGs).
 * A9: y3 = 2*y1 (singular within-class SSCP): the candidate is listed with
 *     missing statistics and tolerance 0 and cannot enter.
 * B1/B2/B4/B5/B6: TYPE=CSSCP, CORR (with STD), COV, pooled PSSCP and SSCP
 *     input data sets; no observations table. B1/B6 hold the PROC CORR
 *     (CSSCP OUTP=, BY g) and PROC REG (OUTSSCP=, BY g) output of the A4 data
 *     as SAS printed it; B2 writes that PROC CORR OUTP= STD and CORR values as
 *     exact expressions. All three listings equal the raw-data listing; the
 *     SAS run read the procedure output, this fixture the literal rows.
 * A5 (last): MAXSTEP=0 is a parameter ERROR (rc 1).
 * SASHELP.FISH is published sample data; the other rows are invented.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data nums; input g y1 y2 @@; datalines;
1 1 2 1 2 3 1 3 3 1 2 1 2 5 4 2 6 6 2 5 5 2 7 4 3 9 1 3 8 2 3 9 3 3 10 2
;
title 'A3';
proc stepdisc data=sashelp.fish maxstep=2; class species; var Weight Length1 Height Width; run;
title 'A4';
proc stepdisc data=nums maxstep=1; class g; var y1 y2; run;
title 'A6';
data none; set nums; if g = 99; run;
proc stepdisc data=none; class g; var y1 y2; run;
title 'A7';
data one; set nums end=e; output; if e then do; g=4; y1=4; y2=4; output; end; run;
proc stepdisc data=one; class g; var y1 y2; run;
title 'A9';
data sing2; set nums; y3 = 2*y1; run;
proc stepdisc data=sing2; class g; var y1 y3 y2; run;
title 'B1';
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
proc stepdisc data=c1; class g; var y1 y2; run;
title 'B2';
data c2(type=corr);
  set c1;
  if _type_ = 'CSSCP' then do;
    _type_ = 'CORR';
    if g = 1 then do; if _name_ = 'y1' then y2 = 1/sqrt(5.5); else y1 = 1/sqrt(5.5); end;
    if g = 2 then do; if _name_ = 'y1' then y2 = -0.25/2.75; else y1 = -0.25/2.75; end;
    if _name_ = 'y1' then y1 = 1; else y2 = 1;
  end;
  output;
  if _type_ = 'MEAN' then do;
    _type_ = 'STD';
    if g = 1 then do; y1 = sqrt(2/3); y2 = sqrt(2.75/3); end;
    if g = 2 then do; y1 = sqrt(2.75/3); y2 = sqrt(2.75/3); end;
    if g = 3 then do; y1 = sqrt(2/3); y2 = sqrt(2/3); end;
    output;
  end;
run;
proc stepdisc data=c2; class g; var y1 y2; run;
title 'B4';
data tcov(type=cov);
  input g _type_ $ _name_ $ y1 y2;
  datalines;
1 N . 4 4
1 MEAN . 2 2.25
1 COV y1 0.6666666666666666 0.3333333333333333
1 COV y2 0.3333333333333333 0.9166666666666666
2 N . 4 4
2 MEAN . 5.75 4.75
2 COV y1 0.9166666666666666 -0.25
2 COV y2 -0.25 0.9166666666666666
3 N . 4 4
3 MEAN . 9 2
3 COV y1 0.6666666666666666 0
3 COV y2 0 0.6666666666666666
;
proc stepdisc data=tcov; class g; var y1 y2; run;
title 'B5';
data tpool(type=csscp);
  input g _type_ $ _name_ $ y1 y2;
  datalines;
1 N . 4 4
1 MEAN . 2 2.25
2 N . 4 4
2 MEAN . 5.75 4.75
3 N . 4 4
3 MEAN . 9 2
. PSSCP y1 6.75 0.25
. PSSCP y2 0.25 7.25
;
proc stepdisc data=tpool; class g; var y1 y2; run;
title 'B6';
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
proc stepdisc data=c6; class g; var y1 y2; run;
title 'A5';
proc stepdisc data=nums maxstep=0; class g; var y1 y2; run;
