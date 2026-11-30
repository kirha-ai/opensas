/* STAT-CALIS-004: PVAR and PCOV statements on the saturated manifest PATH
 * model (pp.1638-1643): named and unnamed free variances and covariances,
 * a shorter PVAR parameter list (log NOTE), a root__ name, k = 1. Unnamed
 * PVAR/PCOV parameters continue the _Parm count of the paths; PVAR rows
 * come first in the variance table and the Optimization Start order, PCOV
 * pairs keep their written Var1/Var2 order; the _Add NOTE appears only
 * for a table with an _Add row. Expected listing = SAS 9.4 / SAS/STAT 15.4
 * run of this program (2026-11-29), except the Optimization Start
 * gradients and Max Abs Gradient Element, where SAS prints rounding
 * residue (about 1E-15) of a true zero and opensas the exact 0 (accepted,
 * user decision 2026-11-29). Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x z;
 datalines;
4 1 1
6 2 1
7 3 2
9 4 1
13 5 3
12 6 2
17 7 4
19 8 3
20 9 5
23 10 3
;
title 'C1 named';
proc calis data=s; path y <=== x z; pvar y = ev, x = vx; run;
title 'C2 unnamed order';
proc calis data=s; path y <=== x z; pvar z x y; run;
title 'C3 pcov named';
proc calis data=s; path y <=== x z; pcov x z = cxz; run;
title 'C4 pcov reversed';
proc calis data=s; path y <=== x z; pcov z x; run;
title 'C5 all';
proc calis data=s; path y <=== x z; pvar y x z; pcov x z; run;
title 'C7 shorter';
proc calis data=s; path y <=== x z; pvar x y = vx; run;
title 'C8 roots';
proc calis data=s; path y <=== x z; pvar x z = v__; run;
title 'C9 one x';
proc calis data=s; path y <=== x; pvar x = vx, y; run;
