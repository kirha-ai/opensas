/* STAT-CAUSALMED-003: continuous mediator (normal-identity mediator model,
 * MEDIATOR p.2388) and continuous treatment (t1/t0 = mean +- 0.5, p.2389).
 * Binary logit outcome (rare-outcome formulas): Q2 continuous T, Q3 both;
 * normal outcome Q4 continuous M without interaction.
 * Invented data; expected listing from SAS 9.4 (2026-11-29).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
data a;
  input t m y c x;
  datalines;
0 0 2.1 0 1.2
0 0 3.4 1 0.5
0 1 4.0 0 2.2
0 0 1.7 1 1.9
0 1 5.2 0 0.3
0 0 2.9 1 1.1
0 1 3.8 2 2.5
0 0 2.2 3 0.8
1 1 6.1 2 1.4
1 0 3.3 4 2.0
1 1 5.9 3 0.9
1 1 7.2 1 1.6
1 0 4.1 0 2.8
1 1 6.6 2 0.4
1 0 2.8 1 1.3
1 1 5.5 5 2.1
0 1 3.1 0 1.0
1 0 3.9 2 1.7
0 0 2.6 1 0.6
1 1 6.8 3 2.4
;
data b; set a; yb = (mod(_n_*7, 10) >= 5); run;
title 'Q2 binary Y bin M cont T';
proc causalmed data=b; class yb m; mediator m = x; model yb = x|m; covar c; run;
title 'Q3 binary Y cont M cont T';
proc causalmed data=b; class yb; mediator c = x; model yb = x c; run;
title 'Q4 normal Y cont M bin T no interaction';
proc causalmed data=b; class t; mediator c = t; model y = t c; covar x; run;
