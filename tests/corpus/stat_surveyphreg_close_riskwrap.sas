/* STAT-SURVEYPHREG-001: ATRISK Risk Set Sum of Weights header wrapping of
   long time variable names (rule in riskHeader, src/stat/surveyphreg.zig):
   a split after '_' in the first fifth is refused (ab_cdefghijkl,
   a_bcdefghi, _abcdefghijklmnop), odd lengths from 17, a trailing '_',
   two '_' with two and three lines, upper case and capitalised words.
   ufjt_yvi_zmd, abcde_f_ghij and abcdefg_hi_jklmnopqrstuv were mispredicted
   by earlier inferred rules; Survival_Time_Days and AB12_CDEFGH_IJ were
   predicted before the SAS run.
 * Invented data. Expected text: the SAS 9.4 (SAS/STAT 15.4) listing of this
   program (sasrun text output, no titles). */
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
data lt; set one;
ab_cdefghijkl=time;
abcdef_ghijklmnopqrstu=time;
abcdefgh_ijklmnopqr=time;
abcdefghijkl_=time;
a_bcdefghi=time;
_abcdefghijklmnop=time;
abcde_f_ghij=time;
ufjt_yvi_zmd=time;
abcdefg_hi_jklmnopqrstuv=time;
abc_defgh_ijkl=time;
abcde_fghijklm_nopqrs=time;
abcd_efg_hijklmno=time;
AB12_CDEFGH_IJ=time;
Survival_Time_Days=time;
abcde_fghijklmnopqrstuvwxyz_12=time;
run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model ab_cdefghijkl*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model abcdef_ghijklmnopqrstu*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model abcdefgh_ijklmnopqr*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model abcdefghijkl_*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model a_bcdefghi*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model _abcdefghijklmnop*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model abcde_f_ghij*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model ufjt_yvi_zmd*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model abcdefg_hi_jklmnopqrstuv*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model abc_defgh_ijkl*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model abcde_fghijklm_nopqrs*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model abcd_efg_hijklmno*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model AB12_CDEFGH_IJ*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model Survival_Time_Days*status(0)=age; run;
proc surveyphreg data=lt atrisk; strata stratum; cluster cluster; weight weight; model abcde_fghijklmnopqrstuvwxyz_12*status(0)=age; run;
