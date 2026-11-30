/* STAT-SURVEYLOGISTIC-001: REPWEIGHTS (SAS/STAT 15.4 Ch.120 pp.9834-9836)
 * with the default jackknife variance (pp.9861-9862): each replicate refits
 * the model with its replicate weights, V = sum_r alpha_r (b_r - b)(b_r - b)'
 * with alpha_r = (R-1)/R or JKCOEFS=, df = R; the Variance Estimation table
 * (Method, Replicate Weights data set, Number of Replicates) follows the
 * Response Profile and Model Information has no Variance Adjustment row.
 * W delete-one-PSU jackknife weights (R = 8); W2 VARMETHOD=JACKKNIFE with
 * JKCOEFS=0.75; W3 four replicates of another construction (held out:
 * predicted by opensas before the SAS run).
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
title 'W';
proc surveylogistic data=rw;
weight weight;
repweights rw1-rw8;
model event(event='1')=age;
run;
title 'W2';
proc surveylogistic data=rw varmethod=jackknife;
weight weight;
repweights rw1-rw8 / jkcoefs=0.75;
model event(event='1')=age;
run;
data rw3; set survey;
array q{4} q1-q4;
do r=1 to 4;
  if mod(id+r,4)=0 then q{r}=0;
  else q{r}=weight*(1+0.1*r)*4/3;
end;
drop r;
run;
title 'W3';
proc surveylogistic data=rw3;
weight weight;
repweights q1-q4;
model event(event='1')=age;
run;
