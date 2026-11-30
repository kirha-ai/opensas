/* STAT-GENMOD-003: MODEL response variable options ORDER=, EVENT=/REF= with
   FIRST/LAST or a level, several together, with PROC DESCENDING/RORDER=
   (SAS/STAT 15.4 ch.51 p.3545); NOINT with a binary response and a CLASS
   effect; CLASS MISSING (variable and global) with blank character levels
   (p.3514). Data: invented. Every expected table is the SAS 9.4 (SAS/STAT
   15.4) listing of these same steps, captured 2026-11-29 with real SAS; only
   the blank line SAS writes at each new page is not reproduced. Nothing is
   regenerated from opensas. */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data b;
input y x g $;
datalines;
1 1 p
0 2 q
0 3 p
1 4 q
1 5 p
0 6 q
1 7 q
1 8 p
0 9 p
1 10 q
;
data m;
input g $ x r n;
datalines;
a 1 0 10
a 2 1 12
b 1 4 10
b 2 6 12
. 1 3 10
. 2 7 12
c 1 3 10
c 2 5 11
;
title 'Q1 order=data';
proc genmod data=b; model y(order=data) = x / dist=bin; run;
title 'Q2 event=first';
proc genmod data=b; model y(event=first) = x / dist=bin; run;
title 'Q3 event=last';
proc genmod data=b; model y(event=last) = x / dist=bin; run;
title 'Q4 ref=first';
proc genmod data=b; model y(ref=first) = x / dist=bin; run;
title 'Q5 order=data desc';
proc genmod data=b; model y(order=data desc) = x / dist=bin; run;
title 'Q6 desc event=0';
proc genmod data=b; model y(desc event='0') = x / dist=bin; run;
title 'Q7 rorder=internal order=data';
proc genmod data=b rorder=internal; model y(order=data) = x / dist=bin; run;
title 'Q8 noint binary class';
proc genmod data=b; class g; model y = g x / dist=bin noint; run;
title 'Q9 class missing';
proc genmod data=m; class g(missing); model r/n = x g / dist=bin; run;
title 'Q10 class missing global';
proc genmod data=m; class g / missing; model r/n = g / dist=bin; run;
title 'Q11 event=last desc';
proc genmod data=b descending; model y(event=last) = x / dist=bin; run;
title 'Q12 order=freq ref=last';
proc genmod data=b; model y(order=freq ref=last) = x / dist=bin; run;
