/* STAT-GENMOD-003: CLASS full-rank parameterizations PARAM=REFERENCE and
   PARAM=EFFECT (global and variable options, REF=FIRST/'level', DESCENDING,
   NOINT, LRCI, two CLASS variables; SAS/STAT 15.4 ch.51 pp.3514-3516, 3551)
   for the events/trials binomial model. Data: published SAS/STAT Example
   51.1 (drug data). Every expected table is the SAS 9.4 (SAS/STAT 15.4)
   listing of these same steps, captured 2026-11-29 with real SAS; only the
   blank line SAS writes at each new page is not reproduced. Nothing is
   regenerated from opensas. */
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
data d2; set drug; length h $1; h = ifc(mod(_n_,2)=0,'u','v'); run;
title 'Q1 param=ref';
proc genmod data=drug; class drug / param=ref; model r/n = x drug / dist=bin; run;
title 'Q2 param=effect';
proc genmod data=drug; class drug / param=effect; model r/n = x drug / dist=bin; run;
title 'Q3 var param=ref ref=first';
proc genmod data=drug; class drug(param=ref ref=first); model r/n = x drug / dist=bin; run;
title 'Q4 param=ref ref=C lrci';
proc genmod data=drug; class drug(ref='C') / param=ref; model r/n = drug x / dist=bin lrci; run;
title 'Q5 two class mixed param';
proc genmod data=d2; class drug(param=effect) h(param=ref); model r/n = x drug h / dist=bin; run;
title 'Q7 param=reference noint';
proc genmod data=drug; class drug / param=reference; model r/n = drug x / dist=bin noint; run;
title 'Q8 param=effect desc';
proc genmod data=drug; class drug(desc) / param=effect; model r/n = x drug / dist=bin; run;
title 'Q9 ref without param var';
proc genmod data=drug; class drug(ref=first) / param=ref; model r/n = x drug / dist=bin; run;
