/* STAT-CAUSALMED-003: CLASS ORDER=FREQ with tied frequencies (with and
 * without DESCENDING) and titled BY-group pages of PROC CAUSALMED on
 * invented data. Expected listing: SAS 9.4 run of this exact program
 * (2026-11-29).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote; ods graphics off;
data d;
 do i=1 to 400;
  x = mod(i*37,101)/25;
  x2 = mod(i*53,89)/30;
  g = 1+mod(i*13,3);
  h = mod(i*17,2);
  u1 = mod(i*7919,997)/997; u2 = mod(i*104729,991)/991; u3=mod(i*1299709,983)/983;
  tr = (u1 < 0.3+0.2*(g=2));
  pm = 1/(1+exp(-(-1+1.2*tr+0.2*x)));  me = (u2<pm);
  py = 1/(1+exp(-(-1.5+0.8*tr+1.0*me+0.5*tr*me-0.3*x+0.4*(g=3)+0.3*h*(g=2)))); yy=(u3<py);
  gm = g; if mod(i,23)=0 then gm=.;
  k = 1+mod(i*7,4); k2 = 1+mod(i*3+2,4); blk=(i>200);
  output; end;
 keep yy me tr g h x x2 gm k k2 blk;
run;
title 'Q1 freq ties';
proc causalmed data=d; class yy me tr k(order=freq) k2(order=freq) / descending; mediator me=tr; model yy=me|tr; covar k k2 x; run;
title 'Q2 freq ties asc';
proc causalmed data=d; class yy me tr k(order=freq) k2(order=freq); mediator me=tr; model yy=me|tr; covar k k2 x; run;
title 'Q3 by with title';
title2 'second';
proc causalmed data=d; by blk; class yy me tr / descending; mediator me=tr; model yy=me|tr; covar x; run;
