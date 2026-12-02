data za; input x y f; datalines;
0 0 0
0 1 9
1 0 11
1 1 3
;
run;
data zd; input x y f; datalines;
0 0 5
0 1 30
1 0 120
1 1 0
;
run;
data zf; input x y f; datalines;
3 0 17
3 5 0
8 0 2
8 5 60
;
run;
proc freq data=za; weight f / zeros; tables x*y / noprint plcorr(adjust converge=0.5); run;
proc freq data=zd; weight f / zeros; tables x*y / noprint plcorr(adjust converge=0.5); run;
proc freq data=zf; weight f / zeros; tables x*y / noprint plcorr(adjust converge=0.5); run;
proc freq data=za; weight f / zeros; tables x*y / noprint plcorr(adjust); run;
