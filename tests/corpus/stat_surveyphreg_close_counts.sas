/* STAT-SURVEYPHREG-001: design counts and df when MODEL values are missing:
 * without CLUSTER only used rows are PSUs (with and without STRATA, and with
 * FREQ: df = sum(f) - strata); a stratum whose every row lacks the covariate
 * is not counted, nor are its clusters. (A cluster without used rows inside a
 * used stratum still counts: stat_surveyphreg_close_nomcar, 4th step.)
 * Invented deterministic data. Expected text: the SAS 9.4 (SAS/STAT 15.4)
 * listing of this program, run with one TITLE per step; the title lines and
 * their page-break blank lines are removed. */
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
data mx; set s; if _n_=3 then age=.; run;
data mss; set s; if stratum=2 then age=.; run;
proc surveyphreg data=mx; strata stratum; weight weight; model time*status(0)=age; run;
proc surveyphreg data=mx; model time*status(0)=age; run;
proc surveyphreg data=mx; strata stratum; weight weight; freq fq; model time*status(0)=age; run;
proc surveyphreg data=mss; strata stratum; cluster cluster; weight weight; model time*status(0)=age; run;
