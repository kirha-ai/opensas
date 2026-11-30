/* STAT-SURVEYREG-001: STRATA / LIST without TOTAL= or RATE= (numeric and
 * character stratum variables, with CLUSTER and WEIGHT) and NOMCAR without
 * excluded observations, with a WEIGHT statement and no nonpositive weights,
 * with CLASS, with STRATA / LIST and with MISSING (p.10102, p.10130,
 * p.10140). Invented data. Expected text: the SAS 9.4 listing of this
 * program.
 */
options nodate nonumber nocenter linesize=160 pagesize=500;
ods graphics off;
data st;
input s c y x w;
datalines;
1 1 3 1 2
1 1 4 2 2
1 2 5 3 2
1 2 7 1 2
2 3 2 2 3
2 3 6 4 3
2 4 5 1 3
2 4 8 3 3
;
title 'LIST numeric';
proc surveyreg data=st; strata s / list; model y = x; run;
title 'LIST with CLUSTER and WEIGHT';
proc surveyreg data=st; strata s / list; cluster c; weight w; model y = x; run;
data stc; set st; length sc $6; sc = ifc(s=1,'alpha','beta'); run;
title 'LIST character';
proc surveyreg data=stc; strata sc / list; model y = x; run;
data stl;
input stratumvar $ y x;
datalines;
a 3 1
a 4 2
a 5 3
b 7 1
b 2 2
b 6 4
;
title 'LIST character, long name';
proc surveyreg data=stl; strata stratumvar / list; model y = x; run;
data nm;
input s y x w k $;
datalines;
1 3 1 2 a
1 4 2 2 b
1 5 . 2 a
1 7 1 2 b
2 2 2 3 a
2 6 4 3 b
2 5 1 3 a
2 8 3 3 b
;
title 'NOMCAR, WEIGHT without nonpositive weights';
proc surveyreg data=nm nomcar; strata s; weight w; model y = x; run;
title 'NOMCAR without excluded observations';
proc surveyreg data=st nomcar; strata s; model y = x; run;
title 'NOMCAR with CLASS';
proc surveyreg data=nm nomcar; strata s; class k; model y = x k / solution; run;
data nm2;
input s y x k $;
datalines;
1 3 1 alpha
1 4 2 beta
1 5 . gamma
1 7 1 beta
2 2 2 alpha
2 6 4 beta
2 5 1 alpha
2 8 3 beta
;
title 'NOMCAR with CLASS, level only in an excluded observation';
proc surveyreg data=nm2 nomcar; strata s; class k; model y = x k / solution; run;
title 'NOMCAR with STRATA / LIST';
proc surveyreg data=nm2 nomcar; strata s / list; model y = x; run;
title 'NOMCAR with MISSING';
proc surveyreg data=nm2 nomcar missing; strata s; model y = x; run;
