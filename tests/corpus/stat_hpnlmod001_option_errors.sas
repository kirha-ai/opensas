/* expect-rc: 1
   STAT-HPNLMOD-001: PROC option range errors on the published enzyme sample.
   SAS 9.4 / STAT 15.4 checks every ALPHA= value even when a later one is
   valid ("The parameter value 1.5 is not within the required range of 0 and
   1.") and rejects a negative DF= ("The parameter value -1 is less than the
   minimum allowed value of 0."); neither step prints anything. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data enzyme;
input conc rate @@;
datalines;
0.26 124.7 0.30 126.9 0.48 135.9 0.50 137.6 0.54 139.6 0.68 141.1 0.82 142.8 1.14 147.6 1.28 149.8 1.38 149.4 1.80 153.9 2.30 152.5 2.44 154.5 2.48 154.7
;
data e2; set enzyme; g = (_n_ > 7); run;
proc hpnlmod data=enzyme alpha=1.5 alpha=0.1 noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
proc hpnlmod data=enzyme df=-1 noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
