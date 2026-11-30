/* STAT-SURVEYLOGISTIC-001: NOMCAR (SAS/STAT 15.4 Ch.120 p.9806, Missing
 * Values pp.9839-9840). Observations with missing MODEL values and a valid
 * weight stay in the variance design as the out-of-domain part: they count
 * in the design (strata, PSUs, n in the (n-1)/(n-p) factor, design df) with
 * zero score contributions, the fit and every displayed total use the
 * nonmissing domain, the missing-value deletion note is not printed, and the
 * Variance Estimation table shows "Missing Values NOMCAR". U with STRATA and
 * CLUSTER (a nonpositive weight and a missing CLUSTER value are still
 * excluded from the design); U2 NOMCAR without missing values; U3 WEIGHT only
 * (df = 95 design observations - 1).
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
data u; set survey;
if _n_=4 then age=.;
if _n_=14 then event=.;
if _n_=24 then weight=0;
if _n_=34 then cluster=.;
run;
title 'U';
proc surveylogistic data=u nomcar;
strata stratum;
cluster cluster;
weight weight;
model event(event='1')=age;
run;
title 'U2';
proc surveylogistic data=survey nomcar;
strata stratum;
cluster cluster;
weight weight;
model event(event='1')=age;
run;
title 'U3';
proc surveylogistic data=u nomcar;
weight weight;
model event(event='1')=age;
run;
