/* STAT-GENMOD-004: Response Level Ordering for a binary response with
   DIST=BINOMIAL (SAS/STAT 15.4 ch.51 pp.3603-3604, response variable options
   p.3545). Invented data. Every expected table is the SAS 9.4 (SAS/STAT 15.4)
   listing of the same steps (titles removed), captured 2026-11-29 with real
   SAS; none is regenerated from opensas.
   Verified rules: levels ascend (ORDER=FORMATTED) by default and the first
   ordered level is the event; PROC DESCENDING and MODEL y(DESCENDING) reverse
   (both together reverse once); RORDER=DATA/FREQ order the response; EVENT='c'
   puts c first, REF='c' the other level; the modeling NOTE carries the
   DESCENDING advice unless PROC DESCENDING or RORDER= is given and wraps at
   LINESIZE; the fit table has no deviance/Pearson rows; Model Information
   shows "Dependent Variable"; Number of Events counts the first level. */
options nocenter linesize=160;
title;
data bin;
input y x g $ r $;
datalines;
0 1.2 a no
1 2.3 b yes
0 0.8 c no
1 3.1 a yes
1 2.7 b yes
0 1.9 c no
1 1.1 a no
0 2.5 b yes
1 3.6 c yes
0 0.4 a no
1 2.2 b yes
0 1.7 c no
1 2.9 a yes
0 1.4 b no
1 0.9 c yes
1 3.3 a yes
0 2.0 b no
1 2.6 c yes
;
data bin2; set bin; if _n_=1 then y=1; else if _n_=2 then y=0; run;
proc genmod data=bin; model y = x / dist=bin; run;
proc genmod data=bin descending; model y = x / dist=binomial; run;
proc genmod data=bin; model y(descending) = x / dist=bin; run;
proc genmod data=bin2 rorder=data; model y = x / dist=bin; run;
proc genmod data=bin descending; class g; model r = g x / dist=bin; run;
proc genmod data=bin; model y(event='1') = x / dist=bin; run;
proc genmod data=bin; model y(ref='1') = x / dist=bin; run;
proc genmod data=bin rorder=freq descending; model r = x / dist=bin; run;
proc genmod data=bin descending; model y(descending) = x / dist=bin; run;
proc genmod data=bin; model y = x / dist=bin link=logit; run;
