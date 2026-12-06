options linesize=max;
%macro fit(id,converge,iter);
ods output PolychoricCorr=fit;
proc corr data=probe polychoric(converge=&converge maxiter=&iter);
var x; with y; freq f; run;
data _null_; set fit; file print;
put  "CORRFIT &id " NObs best32. " " Corr best32. " " StdErr best32. " " WaldChiSq best32. " " LRChiSq best32.; run;
%mend;

data probe; input x y f; datalines;
0 0 300
0 4 0
0 5 0
1 0 420
1 4 180
1 5 396
4 0 0
4 4 0
4 5 396
;
run;
%fit(prior-48,1e-06,200);
