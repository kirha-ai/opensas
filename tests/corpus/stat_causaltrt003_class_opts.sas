/*
 * STAT-CAUSALTRT-003: CLASS DESC (variable and global) with REF='level' and
 * REF=FIRST (DESC reverses, then REF= moves its level to the end), REF='c' /
 * REF='p', DIST=IG (Inverse Gaussian), MISSING for a numeric CLASS variable
 * ('.' level). Invented data. Expected listing: SAS 9.4 (batched real-SAS run
 * 2026-11-28, title lines removed as with TITLE;).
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
    yq = yp + 1; if mod(i,13)=0 then nm = .; else nm = mod(i,3);
    output;
  end;
run;
title;
proc causaltrt data=d method=ipwr; class g(desc) h; psmodel t = g h x1; model y; run;
title;
proc causaltrt data=d method=ipwr; class g(ref='a' desc) h; psmodel t = g h x1; model y; run;
title;
proc causaltrt data=d method=ipwr; class g(ref='b' desc); psmodel t = g x1; model y; run;
title;
proc causaltrt data=d method=ipwr; class g(ref='c') h(ref='p'); psmodel t = g h x1; model y; run;
title;
proc causaltrt data=d method=ipwr; class g h / desc ref=first; psmodel t = g h x1; model y; run;
title;
proc causaltrt data=d method=ipwr; psmodel t = x1; model yq / dist=ig; run;
title;
proc causaltrt data=d method=ipwr; class nm / missing; psmodel t = nm x1; model y; run;
