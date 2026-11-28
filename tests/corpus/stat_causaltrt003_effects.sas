/*
 * STAT-CAUSALTRT-003: PSMODEL effects (crossed g*h, nested h(g), x1*g,
 * polynomial x1*x1, bar x1|g and g|h@1, interaction-only g*h), several CLASS
 * statements, CLASS MISSING (global and per variable), CLASS REF=FIRST with
 * TRUNCATE=/CPREFIX=/LPREFIX=, a treatment listed in CLASS, per-variable
 * ORDER= (+DESC) for the treatment and outcome, PSMODEL ALPHA=/WGTFLAG=,
 * MODEL effects and ALPHA= with IPWR (no outcome model fitted), DIST=POISSON
 * and DIST=GAMMA LINK=LOG (Number of Invalid Responses).
 * Invented data. Expected listing: SAS 9.4 (batched real-SAS run 2026-11-28,
 * each case titled; the title line and its blank line removed, as with TITLE;).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data d;
  length g $1 h $2;
  do i = 1 to 90;
    x1 = mod(i*7, 13);
    k = mod(i, 3);
    if k = 0 then g = 'a'; else if k = 1 then g = 'b'; else g = 'c';
    if mod(i*5, 7) < 3 then h = 'p'; else h = 'q';
    t = (mod(i*i + 3*i, 11) < 5);
    y = x1 + 2*t + mod(i, 4) + 0.5*(g = 'b');
    yp = mod(i*3, 5) + t;
    yb = (mod(i*i, 7) < 3);
    gm = g; if mod(i, 17) = 0 then gm = ' ';
    output;
  end;
run;
title;
proc causaltrt data=d method=ipwr;
  class g h;
  psmodel t = x1 g h g*h;
  model y;
run;
title;
proc causaltrt data=d method=ipwr;
  class g;
  class h;
  psmodel t = g h x1;
  model y;
run;
title;
proc causaltrt data=d method=ipwr;
  class gm / missing;
  psmodel t = gm x1;
  model y;
run;
title;
proc causaltrt data=d method=ipwr;
  class gm(missing) h;
  psmodel t = gm h;
  model y;
run;
title;
proc causaltrt data=d method=ipwr;
  psmodel t(order=data) = x1;
  model yb(order=freq) / dist=bin;
run;
title;
proc causaltrt data=d method=ipw;
  psmodel t(order=internal desc) = x1;
  model yb(order=data desc) / dist=bin;
run;
title;
proc causaltrt data=d method=ipwr;
  psmodel t = x1 / alpha=0.1 wgtflag=2;
  model y = x1 / alpha=0.1;
run;
title;
proc causaltrt data=d method=ipw;
  psmodel t = x1;
  model yp / dist=poisson;
run;
title;
proc causaltrt data=d method=ipwr;
  psmodel t = x1;
  model yp / dist=gamma link=log;
run;
title;
proc causaltrt data=d method=ipwr;
  class g h;
  psmodel t = x1|g x1*x1 g|h@1;
  model y;
run;
title;
proc causaltrt data=d method=ipwr;
  class g(cprefix=1 lprefix=2) h / truncate=1 ref=first;
  psmodel t = g h x1;
  model y;
run;
title;
proc causaltrt data=d method=ipwr;
  class g h;
  psmodel t = g*h;
  model y;
run;
title;
proc causaltrt data=d method=ipwr;
  class t g;
  psmodel t = g x1;
  model y;
run;
