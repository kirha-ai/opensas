%macro fit(id,converge,iter);
ods output PolychoricCorr=fit;
proc corr data=probe polychoric(converge=&converge maxiter=&iter);
var x; with y; freq f; run;
data _null_; set fit; file print;
put  "CORRFIT &id " NObs best32. " " Corr best32. " " StdErr best32. " " WaldChiSq best32. " " LRChiSq best32.; run;
%mend;


data probe; input x y f; datalines;
-13 47 380
-23 -20 340
-18 14 420
-23 14 470
-13 14 570
;
run;
%fit(s010-3x3,1e-06,200);
data probe; input x y f; datalines;
29 15 4800
29 -32 5000
29 41 4900
32 41 4600
42 41 1900
29 -45 5600
;
run;
%fit(s020-3x4,1e-06,200);
