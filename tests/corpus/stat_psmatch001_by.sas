/* expect-rc: 1
 * STAT-PSMATCH-001: BY groups with OUTPUT. Each BY group is a separate
 * analysis (own fit, region, caliper, matching); MATCHID= numbering restarts
 * at 1 in every group and the OUT= rows keep input order. Expected words are
 * a SAS 9.4 run of this program, except that SAS printed _PS_ in HEX16.;
 * the 7.5 values below are those SAS bit patterns converted to decimal
 * (PROC PRINT column layout is STAT-PRINT-001, hence `words`). The grp=1
 * group checks the propensity fit's stopping rule: SAS stops after the
 * second Newton step there (Total Absolute Difference 1.017917, a fully
 * converged fit gives 1.017919). rc 1 comes from the documented
 * not-enough-controls WARNING. Invented data (treatment bits exported from
 * SAS RAND('BERNOULLI',0.5), see stat_psmatch001_greedy.sas).
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods graphics off;
data patients;
length bits $100;
bits='1000111111111110011110110000011000000011100111001010010000100010010110111111001111011101101110100000';
do patientid=1 to 100;
gender=mod(patientid,2);
age=30+mod(patientid*7,45);
bmi=20+mod(patientid,12);
drug=input(substr(bits,patientid,1),1.);
grp=(patientid>50);
output;
end;
drop bits;
run;
title 'BYOUT';
proc psmatch data=patients region=cs;
by grp;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
output out(obs=match)=mby matchid=mid;
run;
proc print data=mby; format _ps_ 7.5; run;
