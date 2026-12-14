data d; input g r c w; datalines;
1 1 1 0
1 1 2 1800
1 2 1 1
1 2 2 2295
2 1 1 298
2 1 2 1
2 2 1 1
2 2 2 0
3 1 1 1
3 1 2 298
3 2 1 0
3 2 2 1
;
run;
ods output CommonOddsRatioTest=ct CommonOddsRatioCL=cl;
proc freq data=d; tables g*r*c; weight w/zeros; exact comor / point midp; run;
ods output close;
data _null_; file print; set ct; if name1 ne ''; put 'FREQHAND|proven-range-qab|' name1 '|' nvalue1 best32.; run;
data _null_; file print; set cl; if name1 in ('XL_COMOR','XU_COMOR'); put 'FREQHAND|proven-range-qab|' name1 '|' nvalue1 best32.; run;
