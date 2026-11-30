/* STAT-GENMOD-003: Class Level Information design-variable layout for
   PARAM=REFERENCE/EFFECT (1-3 design columns, long class names and values,
   a CLASS variable not in the MODEL, a binary response). Data: invented.
   Every expected table is the SAS 9.4 (SAS/STAT 15.4) listing of these same
   steps, captured 2026-11-29 with real SAS; only the blank line SAS writes at
   each new page is not reproduced. Nothing is regenerated from opensas. */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data t;
input treatment $ grp $ k x r n;
datalines;
placebo a 1 1 2 10
placebo b 2 2 3 12
placebo c 3 1 4 10
placebo d 1 2 6 12
active a 2 1 3 10
active b 3 2 7 12
active c 1 3 8 11
active d 2 1 5 10
placebo a 3 3 4 9
active b 1 2 6 11
;
data b; set t; y = (r > 4); run;
title 'R1 two-level long names param=ref';
proc genmod data=t; class treatment / param=ref; model r/n = x treatment / dist=bin; run;
title 'R2 3-level effect';
proc genmod data=t; class k / param=effect; model r/n = k x / dist=bin; run;
title 'R3 4-level ref';
proc genmod data=t; class grp(ref='b') / param=ref; model r/n = grp / dist=bin; run;
title 'R4 two class ref long first';
proc genmod data=t; class treatment grp / param=ref; model r/n = grp treatment / dist=bin; run;
title 'R5 binary param=ref';
proc genmod data=b descending; class treatment / param=ref; model y = x treatment / dist=bin; run;
title 'R6 param=effect two-level';
proc genmod data=t; class treatment(param=effect); model r/n = treatment / dist=bin; run;
title 'R7 param=ref unused class';
proc genmod data=t; class treatment grp / param=ref; model r/n = treatment / dist=bin; run;
title 'R8 2-level effect long';
proc genmod data=t; class grp / param=effect; model r/n = x grp / dist=bin; run;
