/* STAT-HPNLMOD-001: OPTIONS CENTER / NOCENTER, LINESIZE= and NOBYLINE with
   titles and BY groups on the published enzyme sample. SAS 9.4 / STAT 15.4:
   under CENTER every table is centered as a block, titles are centered and
   repeated on every BY page, the BY line is a dashed rule; the Parameter
   Estimates limits header wraps when it would pass LINESIZE (LINESIZE=100);
   NOBYLINE drops the BY line. Expected: the SAS listing of this program,
   except the machine-specific "Number of Threads" (printed truthfully: 1). */
options nodate nonumber center linesize=100 pagesize=max;
title; footnote;
data enzyme;
input conc rate @@;
datalines;
0.26 124.7 0.30 126.9 0.48 135.9 0.50 137.6 0.54 139.6 0.68 141.1 0.82 142.8 1.14 147.6 1.28 149.8 1.38 149.4 1.80 153.9 2.30 152.5 2.44 154.5 2.48 154.7
;
data e2; set enzyme; g = (_n_ > 7); run;
title 'C1 center ls100 by';
proc hpnlmod data=e2;
by g;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
options center linesize=160;
title 'C2 center ls160 by';
title2 'second title';
proc hpnlmod data=e2 noitprint;
by g;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
options center linesize=120;
title 'C3 center ls120';
proc hpnlmod data=enzyme noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
options nocenter linesize=100;
title 'C4 nocenter ls100';
proc hpnlmod data=enzyme noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
options nocenter linesize=101;
title 'C5 nocenter ls101';
proc hpnlmod data=enzyme noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
options nocenter linesize=160 nobyline;
title 'C6 nobyline';
proc hpnlmod data=e2 noitprint;
by g;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
options byline;
