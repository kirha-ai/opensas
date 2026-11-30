/* STAT-SURVEYPHREG-001: FREQ with observations excluded by WEIGHT (missing, zero) and by STRATA/CLUSTER values, FREQ without WEIGHT, without CLUSTER (each frequency copy is its own PSU: df = sum(f) - strata) and FREQ alone.
 * Invented deterministic data (2 strata x 3 clusters x 8 subjects).
 * Expected text: the SAS 9.4 (SAS/STAT 15.4) listing of this program, run
 * with one TITLE per step; the title lines and their page-break blank lines
 * are removed. */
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
data fw; set s; if _n_=3 then weight=.; if _n_=5 then weight=0; run;
data fc; set s; if _n_=3 then cluster=.; if _n_=7 then stratum=.; run;
proc surveyphreg data=fw; strata stratum; cluster cluster; weight weight; freq fq; model time*status(0)=age; run;
proc surveyphreg data=fc; strata stratum; cluster cluster; weight weight; freq fq; model time*status(0)=age; run;
proc surveyphreg data=s; strata stratum; cluster cluster; freq fq; model time*status(0)=age; run;
proc surveyphreg data=s; strata stratum; weight weight; freq fq; model time*status(0)=age; run;
proc surveyphreg data=s; freq fq; model time*status(0)=age; run;
