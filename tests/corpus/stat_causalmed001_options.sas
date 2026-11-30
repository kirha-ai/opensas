/* STAT-CAUSALMED-001: PROC statement basic options on the invented data of
 * stat_causalmed001_invented.sas: ALPHA=0.1 (Wald 90% limits) with DECOMP,
 * PROC DESCENDING (reverses the outcome and mediator levels only),
 * ORDER=DATA, ORDER=FREQ with RORDER=FREQ, and VARDEF=N SINGULAR= NAMELEN=
 * (no effect on the binary-logit listing). Expected listing: SAS 9.4 run of
 * this exact program (2026-11-29).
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
data d; set d; ch = ifc(tr=1,'zz','aa'); run;
proc causalmed data=d decomp alpha=0.1; class yy me tr g / descending; mediator me=tr; model yy=me|tr; covar g x; run;
proc causalmed data=d descending; class yy me tr g; mediator me=tr; model yy=me|tr; covar g x; run;
proc causalmed data=d order=data; class yy me tr g; mediator me=tr; model yy=me|tr; covar g x; run;
proc causalmed data=d order=freq rorder=freq; class yy me tr g; mediator me=tr; model yy=me|tr; covar g x; run;
proc causalmed data=d vardef=n singular=1e-10 namelen=40; class yy me tr g / descending; mediator me=tr; model yy=me|tr; covar g x; run;
