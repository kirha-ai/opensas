options linesize=max;
%macro fit(id,converge,iter);
ods output PolychoricCorr=fit;
proc corr data=probe polychoric(converge=&converge maxiter=&iter);
var x; with y; freq f; run;
data _null_; set fit; file print;
put  "CORRFIT &id " NObs best32. " " Corr best32. " " StdErr best32. " " WaldChiSq best32. " " LRChiSq best32.; run;
%mend;

data probe; input x y f; datalines;
0 0 385
11 0 275
12 0 198
23 0 165
23 19 363
23 23 341
23 27 154
;
run;
%fit(positive-first-freq11-m25,1e-06,25);
data probe; input x y f; datalines;
11 0 250
12 0 180
23 0 150
23 19 330
23 23 310
23 27 140
0 0 350
;
run;
%fit(positive-rotated-freq10-m25,1e-06,25);
data probe; input x y f; datalines;
-11 0 1250
-12 0 900
-23 0 750
-23 19 1650
-23 23 1550
-23 27 700
0 0 1750
;
run;
%fit(reflect-x-rotated-freq50-m25,1e-06,25);
data probe; input x y f; datalines;
0 0 350
11 0 250
12 0 180
23 0 150
23 -19 330
23 -23 310
23 -27 140
;
run;
%fit(reflect-y-first-freq10-m25,1e-06,25);
data probe; input x y f; datalines;
11 0 2500
12 0 1800
23 0 1500
23 -19 3300
23 -23 3100
23 -27 1400
0 0 3500
;
run;
%fit(reflect-y-rotated-freq100-m25,1e-06,25);
