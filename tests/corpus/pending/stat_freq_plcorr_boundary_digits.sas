data sep; input x y f; datalines;
0 0 3500
11 0 2500
12 0 1800
23 0 1500
23 19 3300
23 23 3100
23 27 1400
;
run;
proc freq data=sep; weight f; tables x*y / noprint plcorr(converge=1e-6 maxiter=200); run;
