/* GAP-lifetestwide2: a time variable named TIME makes SurvivalPlot hold both the variable (its own label) and Time2 (label, else name).
 * Invented data. Expected rows: SAS 9.4 / SAS/STAT 15.4 run of this exact program. */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods listing gpath="%sysfunc(pathname(work))";
ods graphics on;
proc format; value $gf 'a'='Alpha' 'b'='Beta'; value $gl 'a'='a_label_of_12c' 'b'='b'; value nf 1='One' 2='Twotwo'; run;
data h; input tt status g $ one $ w longgroupname $ ; 
datalines;
0 1 a x 1 longgroupname_a
1 1 a x 2 longgroupname_a
2 0 b x 1 longgroupname_b
2 1 a x 1 longgroupname_a
4 1 b x 3 longgroupname_b
5 0 a x 1 longgroupname_a
1 0 b x 2 longgroupname_b
3 1 a x 1 longgroupname_a
4 1 b x 1 longgroupname_b
6 0 b x 1 longgroupname_b
7 1 b x 2 longgroupname_b
;
run;
%macro t(tag, ds, stmts);
ods output survivalplot=sp;
proc lifetest data=&ds notable; &stmts run;
proc contents data=sp noprint out=c(keep=name type length label format formatl formatd varnum); run;
proc sort data=c; by varnum; run;
data _null_; set c; put "&tag C " (_all_)(=); run;
data _null_; set sp; put "&tag R " (_all_)(=); run;
%mend;
data hh; input time status g $ lbl; label time='Elapsed days'; datalines;
1 1 a 1
2 0 b 1
2 1 a 1
4 1 b 1
5 0 a 1
1 0 b 1
3 1 a 1
4 1 b 1
6 0 b 1
7 1 b 1
;
run;
%t(V20, hh, time time*status(0); strata g;);
%t(V21, hh, time time*status(0););
