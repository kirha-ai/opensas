/* STAT-HPNLMOD-001: repeated PROC options and DF= on the published enzyme
   sample. SAS 9.4 / STAT 15.4: ALPHA= twice is accepted; GCONV= twice keeps
   the last value (the convergence line names 1E-9); a second DATA= is
   ignored with a WARNING (the first data set E2 is used); NOITPRINT/NOPRINT
   may repeat; DF= (0, 2.5, 3, repeated) is accepted and, without ESTIMATE,
   leaves the listing unchanged. Expected: the SAS listing of this program,
   except the machine-specific "Number of Threads" (printed truthfully: 1). */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data enzyme;
input conc rate @@;
datalines;
0.26 124.7 0.30 126.9 0.48 135.9 0.50 137.6 0.54 139.6 0.68 141.1 0.82 142.8 1.14 147.6 1.28 149.8 1.38 149.4 1.80 153.9 2.30 152.5 2.44 154.5 2.48 154.7
;
data e2; set enzyme; g = (_n_ > 7); run;
title 'R1 alpha twice';
proc hpnlmod data=enzyme alpha=0.1 alpha=0.2 noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
title 'R2 gconv twice';
proc hpnlmod data=enzyme gconv=1e-3 gconv=1e-9;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
title 'R3 noitprint twice data twice';
proc hpnlmod data=e2 data=enzyme noitprint noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
title 'R4 noprint twice';
proc hpnlmod data=enzyme noprint noprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
title 'R5 df=3 df=5';
proc hpnlmod data=enzyme df=3 df=5 noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
title 'R6 df=0';
proc hpnlmod data=enzyme df=0 noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
title 'R7 df=2.5';
proc hpnlmod data=enzyme df=2.5 noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
