%macro fit(id,converge,iter);
ods output PolychoricCorr=fit;
proc corr data=probe polychoric(converge=&converge maxiter=&iter);
var x; with y; freq f; run;
data _null_; set fit; file print;
put  "CORRFIT &id " NObs best32. " " Corr best32. " " StdErr best32. " " WaldChiSq best32. " " LRChiSq best32.; run;
%mend;

data probe; input x y f; datalines;
-78 -70 803
121 135 219
-78 135 3723
121 -144 4015
-78 -138 5402
25 -144 438
-78 -144 438
23 -144 1533
;
run;
%fit(upper-08-c0.3-m2,0.3,2);
data probe; input x y f; datalines;
7 -160 6435
-26 -160 3465
57 44 99
57 -160 2376
-64 44 2772
-64 -34 6831
-64 -88 4158
-64 -160 594
;
run;
%fit(upper-10-c0.3-m2,0.3,2);
