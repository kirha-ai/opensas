/* PROC FREQ AGREE: the confidence limits of the kappa, weighted kappa, PABAK
   and AC1 coefficients of a table stay within [-1, 1] in the listing and in
   the OUTPUT data set; the overall kappa across strata is not bounded
   (Base SAS Procedures Guide: Statistical Procedures, FREQ, Tests and
   Measures of Agreement pp. 215-222). Every value is real SAS 9.4 M9 output:
   upper limits 1.0000 for k1, k3 and each stratum of k4, lower limit -1.0000
   for k2, overall kappa 0.7180 with limits 0.3697 and 1.0664. Invented
   counts. */
options nodate nonumber; ods graphics off;
title;
data k1; input a b n @@; datalines;
1 1 4 1 2 0 2 1 1 2 2 3
;
data k2; input a b n @@; datalines;
1 1 0 1 2 3 2 1 4 2 2 1
;
data k3; input a b n @@; datalines;
1 1 3 1 2 0 1 3 0 2 1 0 2 2 2 2 3 1 3 1 0 3 2 0 3 3 2
;
data k4; input s a b n @@; datalines;
1 1 1 4 1 1 2 0 1 2 1 1 1 2 2 3 2 1 1 3 2 1 2 0 2 2 1 0 2 2 2 2 3 1 1 2 3 1 2 1 3 2 1 0 3 2 2 3
;
proc freq data=k1; weight n; tables a*b / agree noprint; output out=o1 agree; run;
proc freq data=k2; weight n; tables a*b / agree noprint; output out=o2 agree; run;
proc freq data=k3; weight n; tables a*b / agree noprint; output out=o3 agree; run;
proc freq data=k4; weight n; tables s*a*b / agree noprint; output out=o4 agree; run;
proc freq data=k1; weight n; tables a*b / agree(pabak ac1) noprint alpha=.01; run;
data _null_; file print; set o1; put 'O1 ' _kappa_= l_kappa= u_kappa=; run;
data _null_; file print; set o2; put 'O2 ' _kappa_= l_kappa= u_kappa=; run;
data _null_; file print; set o3; put 'O3 ' _kappa_= l_kappa= u_kappa= _wtkap_= l_wtkap= u_wtkap=; run;
data _null_; file print; set o4; put 'O4 ' _kappa_= l_kappa= u_kappa=; run;
