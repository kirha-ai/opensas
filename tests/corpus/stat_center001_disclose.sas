/* STAT-CENTER-001: under OPTIONS CENTER (the SAS default) a statistical
   procedure whose listing is still printed in the NOCENTER layout says so in
   the log (NOTE, status 0); under NOCENTER, and for PROC HPNLMOD (which
   centres its blocks), nothing is added. Invented data. */
options nodate nonumber center linesize=160;
data d;
input x y z w;
datalines;
1 2 3 1
2 1 5 3
3 4 4 2
4 3 7 6
5 6 6 4
6 5 9 7
;
proc cancorr data=d short; var x y; with z w; run;
options nocenter;
proc cancorr data=d short; var x y; with z w; run;
options center;
data enzyme;
input conc rate @@;
datalines;
0.26 124.7 0.30 126.9 0.48 135.9 0.50 137.6 0.54 139.6 0.68 141.1 0.82 142.8 1.14 147.6 1.28 149.8 1.38 149.4 1.80 153.9 2.30 152.5 2.44 154.5 2.48 154.7
;
proc hpnlmod data=enzyme noitprint;
parms theta1=160 theta2=0.1;
model rate ~ residual(theta1*conc/(theta2+conc));
run;
