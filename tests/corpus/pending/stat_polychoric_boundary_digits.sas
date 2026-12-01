%macro fit(id,converge,iter);
ods output PolychoricCorr=fit;
proc corr data=probe polychoric(converge=&converge maxiter=&iter);
var x; with y; freq f; run;
data _null_; set fit; file print;
put  "CORRFIT &id " NObs best32. " " Corr best32. " " StdErr best32. " " WaldChiSq best32. " " LRChiSq best32.; run;
%mend;
data probe; input x y f; datalines;
25 12 256
25 -2 800
-25 15 496
25 15 1120
-13 15 128
25 -18 368
10 15 624
;
run;
%fit(ut1,1e-06,200);
data probe; input x y f; datalines;
0 0 3500
11 0 2500
12 0 1800
23 0 1500
23 19 3300
23 23 3100
23 27 1400
;
run;
%fit(positive-first-freq100-m25,1e-06,25);
data probe; input x y f; datalines;
0 0 1750
-11 0 1250
-12 0 900
-23 0 750
-23 19 1650
-23 23 1550
-23 27 700
;
run;
%fit(reflect-x-first-freq50-m25,1e-06,25);
