data sep1; input x y f; datalines;
25 12 256
25 -2 800
-25 15 496
25 15 1120
-13 15 128
25 -18 368
10 15 624
;
run;
proc freq data=sep1; weight f; tables x*y / noprint plcorr(converge=1e-6 maxiter=200); test plcorr; run;
data sep2; input x y f; datalines;
0 0 385
11 0 275
12 0 198
23 0 165
23 19 363
23 23 341
23 27 154
;
run;
proc freq data=sep2; weight f; tables x*y / noprint plcorr(converge=1e-6 maxiter=25); test plcorr; run;
