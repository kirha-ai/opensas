/* expect-rc: 1
 * STAT-DISCRIM-001 close-out 2: formatted CLASS variable (CLASS p.2661) and
 * the remaining roles/Input Data Sets cases. Expected listing: the SAS 9.4
 * output of this program (batched run 2026-11-29), minus the blank line SAS
 * writes at the top of each page (opensas page convention).
 * F1 FORMAT statement (numeric): levels ordered and shown left-aligned by
 *    formatted value. F2 a grouping format merges levels 1 and 2. F3 a
 *    character format. F4 a format attached in the DATA step. F6/F7 a missing
 *    character/numeric CLASS value with a format: still missing, classified
 *    in a first row (blank / "." left-aligned).
 * U6 DATA= omitted: the most recently created data set.
 * U8 a one-observation level with an observation excluded for a missing VAR
 *    value (exclusion WARNINGs first). U9 the same with FREQ.
 * U1/U2 FREQ/WEIGHT with a TYPE=CSSCP set: WARNING, statement ignored.
 * U3 BY with a TYPE=CSSCP set. U4 TYPE=CSSCP without VAR.
 * Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc format;
  value gf 1='One' 2='Two' 3='Three';
  value grp 1,2='Low' 3='High';
  value $cf 'a'='Zeta' 'b'='Alpha' 'c'='Mid';
run;
data nums; input g y1 y2 w @@; c = substr('abc', g, 1); datalines;
1 1 2 1 1 2 3 2 1 3 3 1 1 2 1 1 2 5 4 1 2 6 6 2 2 5 5 1 2 7 4 1 3 9 1 1 3 8 2 2 3 9 3 1 3 10 2 1
;
title 'F1'; proc discrim data=nums; class g; var y1 y2; format g gf.; run;
title 'F2'; proc discrim data=nums; class g; var y1 y2; format g grp.; run;
title 'F3'; proc discrim data=nums; class c; var y1 y2; format c $cf.; run;
title 'F4'; data att; set nums; format g gf.; run;
proc discrim data=att; class g; var y1 y2; run;
data mg; set nums; if _n_ = 1 then g = .; run;
title 'F6'; data mc; set nums; if _n_ = 1 then c = ' '; run;
proc discrim data=mc; class c; var y1 y2; format c $cf.; run;
title 'F7'; proc discrim data=mg; class g; var y1 y2; format g gf.; run;
title 'U6'; data last1; set nums; run;
proc discrim; class g; var y1 y2; run;
title 'U8'; data one; set nums end=e; output; if e then do; g=4; y1=4; y2=4; output; g=1; y1=.; output; end; run;
proc discrim data=one; class g; var y1 y2; run;
title 'U9'; data onef; set nums end=e; output; if e then do; g=4; y1=4; y2=4; w=1; output; end; run;
proc discrim data=onef; class g; var y1 y2; freq w; run;
title 'U1';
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
data c1f(type=csscp); set c1; f = 2; b = 1; run;
proc discrim data=c1f; class g; var y1 y2; freq f; run;
title 'U2'; proc discrim data=c1f; class g; var y1 y2; weight f; run;
title 'U3'; data c1b(type=csscp); set c1 c1(in=in2); b = 1 + in2; run;
proc sort data=c1b; by b; run;
proc discrim data=c1b; class g; var y1 y2; by b; run;
title 'U4'; proc discrim data=c1; class g; run;
