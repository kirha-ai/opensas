/* STAT-SURVEYLOGISTIC-001: more REPWEIGHTS, NOMCAR and design-statement
 * rules (SAS/STAT 15.4 Ch.120 pp.9803-9840): A1 STRATA and CLUSTER are not
 * used with REPWEIGHTS (log WARNINGs; listing as without them); A2 no
 * WEIGHT: the analysis weight is the average of the replicate weights
 * ("Average of Replicate Weights"); A3 observations excluded for a missing
 * covariate and a zero weight (notes before the Variance Estimation table);
 * A4 BY groups; A5 FREQ (replicate weights times frequencies); B1 NOMCAR
 * with FREQ; B2 NOMCAR with MISSING; B3 NOMCAR with RATE= (FPC Variance
 * Estimation table with the Missing Values row); C2 two STRATA statements
 * and C3 two CLUSTER statements accumulate; C4 estimates and standard errors
 * below 0.01 in magnitude print five decimals.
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
data rw; set survey;
array rw{8} rw1-rw8;
do r=1 to 8;
  rs=1+floor((r-1)/4); rc=1+mod(r-1,4);
  if stratum ne rs then rw{r}=weight;
  else if cluster=rc then rw{r}=0;
  else rw{r}=weight*4/3;
end;
drop r rs rc;
run;
title 'A1';
proc surveylogistic data=rw;
strata stratum;
cluster cluster;
weight weight;
repweights rw1-rw8;
model event(event='1')=age;
run;
title 'A2';
proc surveylogistic data=rw;
repweights rw1-rw8;
model event(event='1')=age;
run;
data rwm; set rw; if _n_=5 then age=.; if _n_=9 then weight=0; run;
title 'A3';
proc surveylogistic data=rwm;
weight weight;
repweights rw1-rw8;
model event(event='1')=age;
run;
title 'A4';
proc surveylogistic data=rw;
by stratum;
weight weight;
repweights rw1-rw8;
model event(event='1')=age;
run;
data rwf; set rw; f=1+mod(_n_,2); run;
title 'A5';
proc surveylogistic data=rwf;
weight weight;
freq f;
repweights rw1-rw8;
model event(event='1')=age;
run;
data u; set survey;
if _n_=4 then age=.;
if _n_=14 then event=.;
if _n_=24 then weight=0;
if _n_=34 then cluster=.;
f=1+mod(_n_,3);
run;
title 'B1';
proc surveylogistic data=u nomcar;
strata stratum;
cluster cluster;
weight weight;
freq f;
model event(event='1')=age;
run;
title 'B2';
proc surveylogistic data=u nomcar missing;
strata stratum;
cluster cluster;
weight weight;
model event(event='1')=age;
run;
title 'B3';
proc surveylogistic data=u nomcar rate=0.1;
strata stratum;
cluster cluster;
weight weight;
model event(event='1')=age;
run;
data c2; set survey; half=(id>6); run;
title 'C2';
proc surveylogistic data=c2;
strata stratum;
strata half;
cluster cluster;
weight weight;
model event(event='1')=age;
run;
title 'C3';
proc surveylogistic data=c2;
strata stratum;
cluster cluster;
cluster half;
weight weight;
model event(event='1')=age;
run;
data big; set survey; age10=age*10; run;
title 'C4';
proc surveylogistic data=big;
strata stratum;
cluster cluster;
weight weight;
model event(event='1')=age10;
run;
