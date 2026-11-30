/* STAT-CAUSALMED-003: PROC CAUSALMED CLASS / COVAR / MEDIATOR on invented
 * data (deterministic arithmetic, no random streams): COVAR crossed and bar
 * effects (CLASS*continuous, CLASS|CLASS, continuous*continuous without main
 * effects, a nonhierarchical CLASS*continuous, continuous|continuous), CLASS
 * variable options REF='level' / REF=FIRST / DESC / ORDER=FREQ / MISSING, the
 * global REF=FIRST, MISSING, CPREFIX=, LPREFIX=. Expected listing: SAS 9.4
 * run of this exact program (2026-11-29).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
ods graphics off;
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
  output; end;
 keep yy me tr g h x x2 gm;
run;
title 'P1 covar g x g*x';
proc causalmed data=d; class yy me tr g / descending; mediator me=tr; model yy=me|tr; covar g x g*x; run;
title 'P2 covar g|h';
proc causalmed data=d; class yy me tr g h / descending; mediator me=tr; model yy=me|tr; covar g|h; run;
title 'P3 covar x*x2 only';
proc causalmed data=d; class yy me tr / descending; mediator me=tr; model yy=me|tr; covar x*x2; run;
title 'P4 g(ref=2)';
proc causalmed data=d; class yy me tr g(ref='2') / descending; mediator me=tr; model yy=me|tr; covar g x; run;
title 'P5 me(ref=first) tr(desc) yy(ref=first)';
proc causalmed data=d; class yy(ref=first) me(ref=first) tr(desc) g; mediator me=tr; model yy=me|tr; covar g x; run;
title 'P6 gm(missing)';
proc causalmed data=d; class yy me tr gm(missing) / descending; mediator me=tr; model yy=me|tr; covar gm x; run;
title 'P6b gm no missing option';
proc causalmed data=d; class yy me tr gm / descending; mediator me=tr; model yy=me|tr; covar gm x; run;
title 'P7 global ref=first';
proc causalmed data=d; class yy me tr g / ref=first; mediator me=tr; model yy=me|tr; covar g x; run;
title 'P8 g(order=freq) cprefix lprefix truncate';
proc causalmed data=d; class yy me tr g(order=freq) / descending cprefix=3 lprefix=4 truncate=8; mediator me=tr; model yy=me|tr; covar g x; run;
title 'P9 covar g*x nonhierarchical';
proc causalmed data=d; class yy me tr g / descending; mediator me=tr; model yy=me|tr; covar g*x; run;
title 'P11 covar x|x2 tr';
proc causalmed data=d; class yy me tr / descending; mediator me=tr; model yy=me|tr; covar x|x2; run;
title 'P13 me(missing) global missing';
proc causalmed data=d; class yy me tr gm / descending missing; mediator me=tr; model yy=me|tr; covar gm x; run;
