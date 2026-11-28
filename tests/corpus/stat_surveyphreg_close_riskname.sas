/* STAT-SURVEYPHREG-001: ATRISK header for long time variable names: no '_' widens the column (abcdefghij, a 32-character name), nine characters fit, '_' wraps into max(9, ceil(len/2)) columns with right-aligned lines (survival_time, survtime_long, t_a_very_long, abcd_efgh_ijkl); without '_' in the first W characters the break is after the first '_' (abcdefghijk_l, abcdefghijkl_mnopq); abcdefgh_ijklmnopqrs, abc_def_ghi_jkl. abcdefghijkl_mnopq and abc_def_ghi_jkl were predicted before the SAS run.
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
data one; set s; if stratum=2 and cluster>1 then delete; run;
data lt; set one; survival_time=time; abcdefghij=time; survtime_long=time; t_a_very_long=time; abcdefghijklmnopqrstuvwxyz123456=time; ninechars=time; abcd_efgh_ijkl=time;
ab_cdefghijkl=time; abcdefghijk_l=time; abcdefgh_ijklmnopqrs=time; abcdefghijkl_mnopq=time; abcdef_ghijklmnopqrstu=time; abc_def_ghi_jkl=time; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model survival_time*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; model abcdefghij*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; model survtime_long*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; model t_a_very_long*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; model abcdefghijklmnopqrstuvwxyz123456*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; model ninechars*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; model abcd_efgh_ijkl*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; model abcdefghijk_l*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; model abcdefgh_ijklmnopqrs*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; model abcdefghijkl_mnopq*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; model abc_def_ghi_jkl*status(0)=age; run;
