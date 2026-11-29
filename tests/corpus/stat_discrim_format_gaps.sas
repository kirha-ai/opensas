/* expect-rc: 2
 * STAT-DISCRIM-001 close-out 2: what stays a loud D-009 gap (rc 2, no
 * listing). A variable listed twice in VAR (SAS 9.4 run: kept twice, so
 * the pooled covariance matrix is singular, owned by the singular-matrix
 * gap); a FORMAT statement for a non-CLASS variable and a format removal
 * (not verified); a formatted CLASS with a TYPE=CSSCP set; a one-observation
 * level with BY. Invented data.
 */
options nosyntaxcheck;
proc format; value gf 1='One' 2='Two' 3='Three'; run;
data nums; input g y1 y2 @@; datalines;
1 1 2 1 2 3 1 3 3 1 2 1 2 5 4 2 6 6 2 5 5 2 7 4 3 9 1 3 8 2 3 9 3 3 10 2
;
proc discrim data=nums; class g; var y1 y1 y2; run;
proc discrim data=nums; class g; var y1 y2; format y1 gf.; run;
proc discrim data=nums; class g; var y1 y2; format g; run;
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
proc discrim data=c1; class g; var y1 y2; format g gf.; run;
data one; set nums end=e; b = 1; output; if e then do; g=4; y1=4; y2=4; output; end; run;
proc discrim data=one; class g; var y1 y2; by b; run;
