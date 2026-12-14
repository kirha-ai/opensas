data d; input g r c w; datalines;
1 1 1 1
1 1 2 0
1 2 1 1
1 2 2 84998
2 1 1 0
2 1 2 1
2 2 1 84997
2 2 2 3
3 1 1 0
3 1 2 1
3 2 1 2
3 2 2 84999
4 1 1 0
4 1 2 1
4 2 1 1
4 2 2 0
;
run;
ods output CommonOddsRatioTest=ct;
proc freq data=d; tables g*r*c; weight w/zeros; exact comor / point midp; run;
ods output close;
data _null_; file print; set ct; if name1 ne ''; put 'FREQHAND|exact-distance-n1o1|' name1 '|' nvalue1 best32.; run;
