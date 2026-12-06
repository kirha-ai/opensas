options linesize=max;
%macro fit(id,converge,iter);
ods output PolychoricCorr=fit;
proc corr data=probe polychoric(converge=&converge maxiter=&iter);
var x; with y; freq f; run;
data _null_; set fit; file print;
put  "CORRFIT &id " NObs best32. " " Corr best32. " " StdErr best32. " " WaldChiSq best32. " " LRChiSq best32.; run;
%mend;

data probe; input x y f; datalines;
26 -108 3048
96 50 127
24 -108 8255
-16 -99 3048
96 -108 8890
-16 -23 8509
-16 -108 3175
-16 50 2159
;
run;
%fit(occupied-03-c1e-10-m200,1e-10,200);
data probe; input x y f; datalines;
49 92 23
-54 39 1219
-91 39 483
-91 53 207
-91 92 506
-91 77 1426
49 39 966
-45 39 1012
;
run;
%fit(occupied-06-c1e-10-m200,1e-10,200);
data probe; input x y f; datalines;
-54 -70 5256
-54 -31 3796
119 -31 73
109 -139 4015
-54 -136 1898
-40 -139 5183
-54 -139 1168
119 -139 2336
;
run;
%fit(occupied-10-c1e-10-m200,1e-10,200);
data probe; input x y f; datalines;
117 -157 352
117 87 11
-37 -157 550
-83 -107 594
-83 -5 770
-83 87 660
41 -157 671
-83 -157 121
;
run;
%fit(occupied-11-c1e-10-m200,1e-10,200);
