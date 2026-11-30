/* STAT-SURVEYREG-001: RATE= and TOTAL= data sets with a BY statement: the
 * secondary data set carries the BY variables and each BY group uses its own
 * observations (with STRATA, and one observation per group without STRATA)
 * (p.10119, p.10124). Invented data. Expected text: the SAS 9.4 listing of
 * this program (NOBYLINE: the BY-line layout is shared and outside this
 * ticket).
 */
options nodate nonumber nocenter linesize=160 pagesize=500 nobyline;
ods graphics off;
data d;
input g s y x;
datalines;
1 1 3 1
1 1 4 2
1 1 6 3
1 2 7 1
1 2 2 2
1 2 6 4
2 1 5 1
2 1 4 3
2 1 9 2
2 2 8 1
2 2 3 2
2 2 6 5
;
data r2;
input g s _rate_;
datalines;
1 1 0.1
1 2 0.2
2 1 0.3
2 2 0.4
;
data t2;
input g _total_;
datalines;
1 100
2 200
;
data t3;
input g s _total_;
datalines;
1 1 30
1 2 40
2 1 50
2 2 60
;
title 'RATE= data set with BY and STRATA';
proc surveyreg data=d rate=r2; by g; strata s / list; model y=x; run;
title 'TOTAL= data set with BY, no STRATA';
proc surveyreg data=d total=t2; by g; model y=x; run;
title 'TOTAL= data set with BY and STRATA';
proc surveyreg data=d total=t3; by g; strata s / list; model y=x; run;
