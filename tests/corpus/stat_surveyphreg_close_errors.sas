/* expect-rc: 1
 * STAT-SURVEYPHREG-001: data errors (SAS 9.4 runs). Every covariate missing
 * or every CLUSTER missing: "ERROR: No valid observations present." and no
 * listing; an empty input with BY: no listing and no error; a MODEL without
 * covariates (with and without WEIGHT/STRATA): the tables through the event
 * summaries, then "ERROR: No nonsingular parameters to estimate.".
 * Invented data; expected text from the SAS listing, title lines removed. */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title;
data s;
do stratum=1 to 2;
do cluster=1 to 3;
do id=1 to 8;
age=20+mod(id*7+cluster*3,31);
time=1+mod(id*13+cluster*5+stratum*3,17)+id/10;
status=mod(id,3);
weight=1+stratum+cluster/4;
sub=mod(id,2);
fq=1+mod(id,3);
output;
end;
end;
end;
run;
data ax; set s; age=.; run;
data cx; set s; cluster=.; run;
data e; set s; stop; run;
proc surveyphreg data=ax; strata stratum; cluster cluster; weight weight; model time*status(0)=age; run;
proc surveyphreg data=cx; strata stratum; cluster cluster; weight weight; model time*status(0)=age; run;
proc surveyphreg data=e; by stratum; strata stratum; cluster cluster; weight weight; model time*status(0)=age; run;
proc surveyphreg data=s; strata stratum; cluster cluster; weight weight; model time*status(0)=; run;
proc surveyphreg data=s; cluster cluster; model time*status(0)=; run;
