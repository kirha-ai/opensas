/* STAT-SURVEYPHREG-001: NOMCAR (p.10043): without missing values; missing time, covariate and WEIGHT; a whole cluster missing the covariate (with the default exclusion for comparison); without CLUSTER; in BY groups; one missing covariate.
 * Invented deterministic data (2 strata x 3 clusters x 8 subjects).
 * Expected text: the SAS 9.4 (SAS/STAT 15.4) listing of this program, run
 * with one TITLE per step; the title lines and their page-break blank lines
 * are removed; the two BY lines follow the opensas centering convention
 * (as in stat_surveyphreg_taylor). */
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
data mt; set s; if _n_=3 then time=.; if _n_=10 then age=.; if _n_=20 then weight=.; run;
data mcl; set s; if cluster=2 and stratum=1 then age=.; run;
proc surveyphreg data=s nomcar; strata stratum; cluster cluster; weight weight; model time*status(0)=age; run;
proc surveyphreg data=mt nomcar; strata stratum; cluster cluster; weight weight; model time*status(0)=age; run;
proc surveyphreg data=mcl nomcar; strata stratum; cluster cluster; weight weight; model time*status(0)=age; run;
proc surveyphreg data=mcl; strata stratum; cluster cluster; weight weight; model time*status(0)=age; run;
proc surveyphreg data=mt nomcar; strata stratum; weight weight; model time*status(0)=age; run;
proc surveyphreg data=mt nomcar; by stratum; cluster cluster; weight weight; model time*status(0)=age; run;
proc surveyphreg data=mx nomcar; strata stratum; cluster cluster; weight weight; model time*status(0)=age; run;
