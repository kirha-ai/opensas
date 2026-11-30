/* STAT-SURVEYMEANS-001: TOTAL= and RATE= (value and data set) with a
 * missing analysis value (physical pp.9916, 9934-9935). Invented data.
 * Expected listing: SAS 9.4 output of this exact program (2026-11-29; blank
 * lines at step boundaries dropped). The nonmissing subset keeps the
 * sampling rates of the whole sample's strata (z: f_h = 3/50 and 4/50 give
 * SE 0.384708, by hand). RATE= data set: _RATE_ as proportion or
 * percentage; STRATA / LIST shows only Samp Rate, one decimal from 10%.
 */
options nodate nonumber nocenter linesize=160;
data st;
input s y z;
datalines;
1 3 1
1 5 .
1 4 2
2 8 3
2 9 4
2 7 .
2 6 5
;
data tot; input s _total_; datalines;
1 10
2 20
;
data rt; input s _rate_; datalines;
1 0.3
2 0.25
;
data rtp; input s _rate_; datalines;
1 30
2 25
;
title 'T1 total data with missing analysis';
proc surveymeans data=st total=tot; var y z; strata s; run;
title 'T2 total value with missing analysis list';
proc surveymeans data=st total=50; var y z; strata s / list; run;
title 'T3 rate data';
proc surveymeans data=st rate=rt; var y z; strata s; run;
title 'T4 rate data percent list';
proc surveymeans data=st rate=rtp; var y; strata s / list; run;
title 'T5 rate value list';
proc surveymeans data=st rate=0.2; var y; strata s / list; run;
