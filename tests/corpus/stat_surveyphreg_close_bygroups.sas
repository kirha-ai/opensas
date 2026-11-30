/* expect-rc: 1
 * STAT-SURVEYPHREG-001: BY-group and all-missing rules (SAS 9.4 runs): no covariates in BY groups (each group's tables through the event summaries, then ERROR "No nonsingular parameters to estimate." per group); no covariates with ATRISK (the risk table, then the ERROR, no single-cluster WARNING); a BY group whose every covariate is missing (ERROR "No valid observations present.", the other group prints) or whose every WEIGHT is missing ("No nonmissing observations."); NOMCAR with every covariate missing ("No valid observations present.", no listing).
 * Invented deterministic data. Expected text: the SAS 9.4 (SAS/STAT 15.4)
 * listing of this program, run with one TITLE per step; the title lines and
 * their page-break blank lines are removed; the BY lines follow the opensas centering convention (as in stat_surveyphreg_taylor). */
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
data one; set s; if stratum=2 and cluster>1 then delete; run;
data bx; set s; if stratum=2 then age=.; run;
data bw; set s; if stratum=2 then weight=.; run;
data mx; set s; age=.; run;
proc surveyphreg data=s; by stratum; cluster cluster; weight weight; model time*status(0)=; run;
proc surveyphreg data=one atrisk; strata stratum; cluster cluster; weight weight; model time*status(0)=; run;
proc surveyphreg data=bx; by stratum; cluster cluster; weight weight; model time*status(0)=age; run;
proc surveyphreg data=bw; by stratum; cluster cluster; weight weight; model time*status(0)=age; run;
proc surveyphreg data=mx nomcar; strata stratum; cluster cluster; weight weight; model time*status(0)=age; run;
