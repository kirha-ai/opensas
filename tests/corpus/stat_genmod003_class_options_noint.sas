/* STAT-GENMOD-003: CLASS statement options (DESCENDING, ORDER=, REF= with the
   GLM parameterization, global PARAM=GLM; SAS/STAT 15.4 ch.51 pp.3514-3516)
   and the MODEL option NOINT (p.3551) for the events/trials binomial model.
   Data: published SAS/STAT Example 51.1 (drug data). Every expected table is
   the SAS 9.4 (SAS/STAT 15.4) listing of these same steps, captured
   2026-11-29 with real SAS; only the blank line SAS writes at each new page
   is not reproduced. Nothing is regenerated from opensas. */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data drug;
input drug$ x r n @@;
datalines;
A .1 1 10 A .23 2 12 A .67 1 9
B .2 3 13 B .3 4 15 B .45 5 16 B .78 5 13
C .04 0 10 C .15 0 11 C .56 1 12 C .7 2 12
D .34 5 10 D .6 5 9 D .7 8 10
E .2 12 20 E .34 15 20 E .56 13 15 E .8 17 20
;
title 'P1 ref=B';
proc genmod data=drug; class drug(ref='B'); model r/n = x drug / dist=bin; run;
title 'P2 desc';
proc genmod data=drug; class drug(desc); model r/n = x drug / dist=bin; run;
title 'P3 global order=data desc';
proc genmod data=drug; class drug / order=data desc; model r/n = x drug / dist=bin; run;
title 'P4 ref=first var';
proc genmod data=drug; class drug(ref=first); model r/n = x drug / dist=bin; run;
title 'P5 global ref=first param=glm';
proc genmod data=drug; class drug / ref=first param=glm; model r/n = x drug / dist=bin; run;
title 'P6 noint x drug';
proc genmod data=drug; class drug; model r/n = x drug / dist=bin noint; run;
title 'P7 noint drug x lrci';
proc genmod data=drug; class drug; model r/n = drug x / dist=bin noint lrci; run;
title 'P8 noint x only';
proc genmod data=drug; model r/n = x / dist=bin noint; run;
title 'P9 desc ref=C';
proc genmod data=drug; class drug(desc ref='C'); model r/n = x drug / dist=bin; run;
title 'P10 var order=freq';
proc genmod data=drug; class drug(order=freq); model r/n = x drug / dist=bin; run;
title 'P11 global desc, var ref';
proc genmod data=drug; class drug(ref='D') / desc; model r/n = x drug / dist=bin; run;
title 'P12 ref=last var';
proc genmod data=drug; class drug(ref=last); model r/n = x drug / dist=bin; run;
