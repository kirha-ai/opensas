data t34; input x y f; length xc yc $1; xc=substr('abc',(x=0)*1+(x=7)*2+(x=9)*3,1); yc=substr('pqrs',(y=-5)*1+(y=3)*2+(y=5)*3+(y=8)*4,1); datalines;
0 -5 55
0 3 102
0 5 193
0 8 20
7 -5 41
7 3 61
7 5 8
7 8 33
9 -5 71
9 3 97
9 5 67
9 8 90
;
run;
proc freq data=t34; weight f; tables x*y / noprint plcorr(converge=0.89) cl; run;
proc freq data=t34; weight f; tables xc*yc / noprint plcorr(converge=0.89) cl; run;
proc freq data=t34; weight f; tables x*y / noprint plcorr(converge=0.89) cl scores=rank; run;
proc freq data=t34; weight f; tables xc*y / noprint plcorr(converge=0.89) cl; run;
proc freq data=t34; weight f; tables x*y / noprint plcorr cl; test plcorr; run;
