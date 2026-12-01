data rare00; input x y f; datalines;
-29 103 161
115 -133 7
-29 -35 301
115 103 70
101 103 210
-29 -133 42
-24 103 343
-29 71 399
;
run;
proc freq data=rare00; weight f; tables x*y / noprint plcorr; run;
data rare03; input x y f; datalines;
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
proc freq data=rare03; weight f; tables x*y / noprint plcorr; run;
data rare05; input x y f; datalines;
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
proc freq data=rare05; weight f; tables x*y / noprint plcorr; run;
