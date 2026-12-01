%macro fit(id,converge,iter);
ods output PolychoricCorr=fit;
proc corr data=probe polychoric(converge=&converge maxiter=&iter);
var x; with y; freq f; run;
data _null_; set fit; file print;
put  "CORRFIT &id " NObs best32. " " Corr best32. " " StdErr best32. " " WaldChiSq best32. " " LRChiSq best32.; run;
%mend;


data probe; input x y f; datalines;
8 10 1280
0 10 520
37 10 1760
-37 -29 960
37 19 2400
0 -26 2000
37 22 680
15 10 400
-37 -26 480
;
run;
%fit(s118-5x5,1e-06,200);
