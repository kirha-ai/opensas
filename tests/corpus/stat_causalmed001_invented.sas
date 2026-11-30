/* STAT-CAUSALMED-001: PROC CAUSALMED on invented data (deterministic
 * arithmetic, no random streams): binary outcome / mediator / treatment with
 * logit models, a CLASS and a continuous covariate; ascending and DESCENDING
 * level order, DECOMP, EVALUATE with a mediator level (with and without
 * NODECOMP), FREQ, WEIGHT, FREQ+WEIGHT, a model without the T*M interaction,
 * and BY groups with different data. Expected listing: SAS 9.4 run of this
 * exact program (2026-11-29).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
ods graphics off;
data d;
 do i=1 to 400;
  x = mod(i*37,101)/25;
  g = 1+mod(i*13,3);
  u1 = mod(i*7919,997)/997; u2 = mod(i*104729,991)/991; u3=mod(i*1299709,983)/983;
  tr = (u1 < 0.3+0.2*(g=2));
  pm = 1/(1+exp(-(-1+1.2*tr+0.2*x)));  me = (u2<pm);
  py = 1/(1+exp(-(-1.5+0.8*tr+1.0*me+0.5*tr*me-0.3*x+0.4*(g=3)))); yy=(u3<py);
  f = 1+mod(i,3); w = 0.5+mod(i,4)/2;
  blk = (i > 200);
  output; end;
 keep yy me tr g x f w blk;
run;
proc causalmed data=d decomp; class yy me tr g; mediator me=tr; model yy=me|tr; covar g x;
 evaluate 'E1' me='0' / nodecomp; evaluate 'E2' me='1'; run;
proc causalmed data=d; class yy me tr g / descending; mediator me=tr; model yy=me|tr; covar g x; freq f; run;
proc causalmed data=d; class yy me tr g / descending; mediator me=tr; model yy=me|tr; covar g x; weight w; run;
proc causalmed data=d decomp; class yy me tr g / descending; mediator me=tr; model yy=me tr; covar g x; run;
proc causalmed data=d; class yy me tr g / descending; mediator me=tr; model yy=me|tr; covar g x; freq f; weight w; run;
proc sort data=d; by blk; run;
proc causalmed data=d; by blk; class yy me tr g / descending; mediator me=tr; model yy=me|tr; covar g x; freq f; run;
