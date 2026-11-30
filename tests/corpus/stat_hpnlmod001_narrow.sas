/* STAT-HPNLMOD-001: the narrowest LINESIZE values opensas accepts, on the
   published enzyme sample: NOCENTER LINESIZE=94 and CENTER LINESIZE=99.
   SAS 9.4 / STAT 15.4 keeps every table header (Iteration History, ANOVA,
   Initial Parameter Values) on one line and wraps only the Parameter
   Estimates limits header into the 26 columns left before LINESIZE.
   Expected: the SAS listing of this program, except the machine-specific
   "Number of Threads" (printed truthfully: 1). */
options nodate nonumber nocenter linesize=94 pagesize=max;
title; footnote;
data enzyme;
input conc rate @@;
datalines;
0.26 124.7 0.30 126.9 0.48 135.9 0.50 137.6 0.54 139.6 0.68 141.1 0.82 142.8 1.14 147.6 1.28 149.8 1.38 149.4 1.80 153.9 2.30 152.5 2.44 154.5 2.48 154.7
;
title 'W1 nocenter ls94';
proc hpnlmod data=enzyme;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
options center linesize=99;title 'W2 center ls99';
proc hpnlmod data=enzyme;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
