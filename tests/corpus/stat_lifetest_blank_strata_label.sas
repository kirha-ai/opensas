/* GAP-lifetestwide: a blank label on the STRATA variable counts as none: the
 * SurvivalPlot data set's Stratum variable is labelled with the variable NAME
 * (SAS 9.4 / SAS/STAT 15.4 run).  Invented data. */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods listing gpath="%sysfunc(pathname(work))";
ods graphics on;
data h; input time status sex $; label sex=' ';
datalines;
1 1 f
2 0 m
2 1 f
4 1 m
5 0 f
1 0 m
3 1 f
4 1 m
6 0 f
7 1 m
;
run;
ods output survivalplot=sp;
proc lifetest data=h notable; time time*status(0); strata sex; run;
data _null_; set sp(obs=1); l = vlabel(stratum); put 'LBL ' l=; run;
