/* expect-rc: 1
 * STAT-CAUSALMED-003: SAS 9.4 (verified 2026-11-29): the mediator variable
 * in the COVAR statement is a user error ("You cannot specify the mediator
 * variable, me, in the COVAR statement.") with no output. Invented data.
 */
options nodate nonumber nocenter;
title; footnote;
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
proc causalmed data=d; class yy me tr / descending; mediator me=tr; model yy=me|tr; covar x me; run;
