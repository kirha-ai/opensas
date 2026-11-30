/* STAT-SURVEYLOGISTIC-001: observation selection and design-role rules of
 * PROC SURVEYLOGISTIC (SAS/STAT 15.4 Ch.120 pp.9803-9840): P two CLUSTER
 * variables (Cluster Variables header, PSUs = crossed values); Q observations
 * excluded for several reasons (a missing MODEL value is counted first, then
 * a missing/nonpositive WEIGHT, then a missing STRATA/CLUSTER value without a
 * note); Q2 the same with FREQ (FREQ 0 with a missing covariate counts as a
 * missing value; FREQ 0 with a negative WEIGHT once); R MISSING with RATE=
 * (Missing Levels row in the FPC Variance Estimation table); S MISSING
 * without any missing design value (row still shown); T, T2 FREQ with
 * missing MODEL and design values, with and without STRATA/CLUSTER; X NOSORT
 * on data grouped by STRATA and CLUSTER and NAMELEN=25 (no effect here).
 * Q2 also pins the rank-correlation intervals of length 1/500 (p.9872) and
 * five-decimal estimates below 0.01 in magnitude (Q, Q2).
 * Expected output is the SAS 9.4 listing of this exact program (one real-SAS
 * run, 2026-11-29); the blank page-start line before each new page's title
 * is dropped as in every titled corpus fixture. Data: invented design; the
 * 0/1 responses are the SAS draws for streaminit 722,
 * rand('bernoulli',0.3), written literally. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
data survey;
array e{96} _temporary_ (
0 0 1 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 1 0 0 1 0 1 1 0 0 0 1 1 1 1 0 0 0 0 0 0 1 0 0 0 0 0 1 1 0 0 0 1 1 1 0 0 0 0 0 1 0 1 1 0 0 1 1 0 1 0 );
k=0;
do stratum=1 to 2;
do cluster=1 to 4;
do id=1 to 12;
k+1;
age=20+mod(id*7+cluster,45);
event=e{k};
weight=2+stratum+cluster/10;
output;
end;
end;
end;
drop k;
run;
data c2; set survey; half=(id>6); run;
title 'P';
proc surveylogistic data=c2;
strata stratum;
cluster cluster half;
weight weight;
model event(event='1')=age;
run;
data mr; set survey;
if _n_=3 then do; age=.; weight=0; end;
if _n_=10 then do; event=.; stratum=.; end;
if _n_=20 then do; weight=.; cluster=.; end;
if _n_=30 then do; age=.; cluster=.; end;
run;
title 'Q';
proc surveylogistic data=mr;
strata stratum;
cluster cluster;
weight weight;
model event(event='1')=age;
run;
data mf; set survey; f=1+mod(_n_,3);
if _n_=3 then do; age=.; f=0; end;
if _n_=11 then f=.;
if _n_=12 then do; weight=-1; f=0; end;
run;
title 'Q2';
proc surveylogistic data=mf;
strata stratum;
cluster cluster;
weight weight;
freq f;
model event(event='1')=age;
run;
data m2; set survey;
if _n_=40 then stratum=.;
if _n_=50 then cluster=.;
if _n_=60 then event=.;
run;
title 'R';
proc surveylogistic data=m2 missing rate=0.1;
strata stratum;
cluster cluster;
weight weight;
model event(event='1')=age;
run;
title 'S';
proc surveylogistic data=survey missing;
strata stratum;
cluster cluster;
weight weight;
model event(event='1')=age;
run;
data tf; set survey; f=1+mod(_n_,3);
if _n_=4 then age=.;
if _n_=14 then event=.;
if _n_=24 then stratum=.;
if _n_=34 then cluster=.;
run;
title 'T';
proc surveylogistic data=tf;
strata stratum;
cluster cluster;
weight weight;
freq f;
model event(event='1')=age;
run;
title 'T2';
proc surveylogistic data=tf;
weight weight;
freq f;
model event(event='1')=age;
run;
title 'X';
proc surveylogistic data=survey nosort namelen=25;
strata stratum;
cluster cluster;
weight weight;
model event(event='1')=age;
run;
