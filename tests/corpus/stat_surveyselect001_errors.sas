/* expect-rc: 1
 * STAT-SURVEYSELECT-001: documented and SAS 9.4-verified invalid inputs (missing _NSIZE_, n > N, n = 0, short SAMPSIZE= list, unsorted strata, SIZE with SRS, empty input).
 * Invented data; messages and listing = SAS 9.4 log/output of the same steps. */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data a; do x=1 to 10; output; end; run;
data b; do x=1 to 20; output; end; run;
data s; length g $1; do x=1 to 10; if x<=2 then g=' '; else if x<=6 then g='A'; else g='B'; output; end; run;
data ns; length g $1; input g $ _nsize_; datalines;
. 1
A 2
B .
;
data u; length g $1; input g $ x; datalines;
B 1
A 2
B 3
;
data e; x=1; stop; run;
title 'Q'; proc surveyselect data=s n=ns seed=11 out=q1; strata g; run; proc print data=q1; run;
title 'T1'; proc surveyselect data=s n=11 seed=1 out=t1; run;
title 'T2'; proc surveyselect data=s n=0 seed=1 out=t2; run;
title 'T3'; proc surveyselect data=s n=(1 2) seed=1 out=t3; strata g; run;
title 'T4'; proc surveyselect data=u n=1 seed=1 out=t4; strata g; run;
title 'T6'; proc surveyselect data=s method=srs n=3 seed=1 out=t6; size x; run;
title 'T7'; proc surveyselect data=e n=1 seed=1 out=t7; run;
