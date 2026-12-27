/* GAP-lifetestlimits: ODS OUTPUT SurvivalPlot= for a zero event time, a formatted
 * STRATA variable (character or numeric, the Stratum length follows the longest
 * label), and WEIGHT (AtRisk/Event weighted, format (digits+2).1).
 * Invented data. Expected rows: SAS 9.4 / SAS/STAT 15.4 run of this exact program. */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods listing gpath="%sysfunc(pathname(work))";
ods graphics on;
proc format; value $gf 'a'='Alpha' 'b'='Beta'; value $gl 'a'='a_label_of_12c' 'b'='b'; value nf 1='One' 2='Twotwo'; run;
data h; input tt status g $ w;
datalines;
0 1 a 1
1 1 a 2
2 0 b 1
2 1 a 1
4 1 b 3
5 0 a 1
1 0 b 2
3 1 a 1
4 1 b 1
6 0 b 1
7 1 b 2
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
data h1; set h; where tt>0; length g1 $1; g1=g; n=(g='b')+1; run;
%t(V1, h, time tt*status(0); strata g;);
%t(V3, h1, time tt*status(0); strata g; format g $gf.;);
%t(V4, h1, time tt*status(0); strata g; weight w;);
%t(V6, h1, time tt*status(0); weight w;);
%t(V9, h1, time tt*status(0); strata n; format n nf.;);
%t(V10, h1, time tt*status(0); strata g1; format g1 $gl.;);
