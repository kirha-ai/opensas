%macro fit(id,converge,iter);
ods output PolychoricCorr=fit;
proc corr data=probe polychoric(converge=&converge maxiter=&iter);
var x; with y; freq f; run;
data _null_; set fit; file print;
put  "CORRFIT &id " NObs best32. " " Corr best32. " " StdErr best32. " " WaldChiSq best32. " " LRChiSq best32.; run;
%mend;

data probe; input x y f; datalines;
41 -105 133
-59 106 49
-59 -105 182
-59 -75 434
41 106 7
31 -105 273
-16 -105 476
-59 30 392
;
run;
%fit(occupied-05-c1e-4-m200,1e-4,200);
data probe; input x y f; datalines;
41 -105 133
-59 106 49
-59 -105 182
-59 -75 434
41 106 7
31 -105 273
-16 -105 476
-59 30 392
;
run;
%fit(occupied-05-c1e-06-m200,1e-06,200);
