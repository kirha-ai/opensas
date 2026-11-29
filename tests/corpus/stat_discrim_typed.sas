/* expect-rc: 1
 * STAT-DISCRIM-001 close-out 3: TYPE= input shapes settled by a SAS 9.4 run
 * (2026-11-29). Expected listing: SAS output of this program, minus the
 * blank line SAS writes at the top of each page (opensas page convention).
 * K1/K2 TYPE=CSSCP without VAR with FREQ/WEIGHT: WARNING, statement ignored,
 *    the FREQ/WEIGHT variable is not analysed. K3/K4 formatted CLASS (FORMAT
 *    statement / attached) with TYPE=CSSCP: formatted levels. K5 TYPE=SSCP
 *    without VAR: Intercept is not analysed, variables in data set order.
 * Invented data (rows as in stat_stepdisc_close.sas B1/B6).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc format; value gf 1='One' 2='Two' 3='Three'; run;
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
data c1f(type=csscp); set c1; f = 2; run;
title 'K1'; proc discrim data=c1f; class g; freq f; run;
title 'K2'; proc discrim data=c1f; class g; weight f; run;
title 'K3'; proc discrim data=c1; class g; var y1 y2; format g gf.; run;
data c1a(type=csscp); set c1; format g gf.; run;
title 'K4'; proc discrim data=c1a; class g; var y1 y2; run;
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
title 'K5'; proc discrim data=c6; class g; run;
