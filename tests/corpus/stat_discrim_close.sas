/* expect-rc: 1
 * STAT-DISCRIM-001 close-out (PDF pp.2652-2664, Input Data Sets pp.2675-2676).
 * Expected listing: the SAS 9.4 output of this program (batched run
 * 2026-11-29), minus the blank line SAS writes at the top of each page
 * (opensas page convention).
 * D1: an empty input data set gives a NOTE and no listing.
 * D2-D7: duplicate declarations. Two CLASS, FREQ, WEIGHT or ID statements:
 *     the first is used; VAR statements accumulate; two BY statements: the
 *     last is used (D8, last: the sort check names only b, rc 1).
 * T1-T5: TYPE=CSSCP, CORR (+STD), COV, pooled PSSCP and SSCP input (rows as
 *     in stat_stepdisc_close.sas): no observations table and no
 *     resubstitution summary. T1, T2 and T5 hold the class summaries of the
 *     nums data and equal its listing; T3 (one COV entry -0.25) and T4 (its
 *     own PSSCP) differ, as the hand arithmetic of their rows gives.
 * Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data nums; input g y1 y2 w @@; w2 = 1 + (g=2); b = 1 + (y1 > 5); datalines;
1 1 2 1 1 2 3 2 1 3 3 1 1 2 1 1 2 5 4 1 2 6 6 2 2 5 5 1 2 7 4 1 3 9 1 1 3 8 2 2 3 9 3 1 3 10 2 1
;
title 'D1'; data none; set nums; if g = 99; run;
proc discrim data=none; class g; var y1 y2; run;
title 'D2'; proc discrim data=nums; class w; class g; var y1 y2; run;
title 'D3'; proc discrim data=nums; class g; var y1; var y2; run;
title 'D4'; proc discrim data=nums; class g; var y1 y2; freq w; freq w2; run;
title 'D5'; proc discrim data=nums; class g; var y1 y2; weight y1; weight w; run;
title 'D6'; proc discrim data=nums; class g; var y1 y2; weight w; weight y1; run;
title 'D7'; proc discrim data=nums; class g; var y1 y2; id w; id y1; run;
title 'T1';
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
proc discrim data=c1; class g; var y1 y2; run;
title 'T2';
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
proc discrim data=c2; class g; var y1 y2; run;
title 'T3';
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
proc discrim data=tcov; class g; var y1 y2; run;
title 'T4';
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
proc discrim data=tpool; class g; var y1 y2; run;
title 'T5';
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
proc discrim data=c6; class g; var y1 y2; run;
title 'D8';
proc sort data=nums out=sw; by w; run;
proc discrim data=sw; class g; var y1 y2; by w; by b; run;
