/* expect-rc: 2
   STAT-HPNLMOD-001 boundary: FMTLIBXML= / XMLFORMAT= load a user-defined
   format XML stream in SAS (an absent stream is a SAS ERROR); opensas has no
   format-stream reader, so the step fails visibly (D-009 gap) and prints
   nothing. Data: the published enzyme sample. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data enzyme;
input conc rate @@;
datalines;
0.26 124.7 0.30 126.9 0.48 135.9 0.50 137.6 0.54 139.6 0.68 141.1 0.82 142.8 1.14 147.6 1.28 149.8 1.38 149.4 1.80 153.9 2.30 152.5 2.44 154.5 2.48 154.7
;
data e2; set enzyme; g = (_n_ > 7); run;
filename fx temp;
proc hpnlmod data=enzyme fmtlibxml=fx noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
