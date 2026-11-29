/* expect-rc: 2
 * STAT-DISCRIM-001 close-out: what stays a loud D-009 gap (rc 2, no
 * listing). TYPE=LINEAR calibration input (STAT-DISCRIM-006); an incomplete
 * TYPE=CSSCP set (a class without N). Typed input without VAR or with FREQ
 * is analysed since close-out 2 (SAS 9.4 run; stat_discrim_format.sas).
 * Invented data.
 */
options nosyntaxcheck;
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
;
data lin(type=linear); set c1; run;
proc discrim data=lin; class g; var y1 y2; run;
data part(type=csscp); set c1; if g = 2 and _type_ = 'N' then delete; run;
proc discrim data=part; class g; var y1 y2; run;
