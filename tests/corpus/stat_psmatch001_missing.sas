/* expect-rc: 1
 * STAT-PSMATCH-001: missing values and observation selection, checked
 * against SAS 9.4 runs of these steps. A missing BY value forms its own BY
 * group (first after sorting); a missing value in any CLASS variable drops
 * the observation even when the variable is not a PSMODEL effect (93 of 100
 * used); an ASSESS VAR= variable outside PSMODEL/CLASS that has missing
 * values is dropped with a WARNING; the ID statement takes several
 * variables and, without NMATCHMOST=, only draws a WARNING; unsorted BY
 * input is an ERROR (rc 1). Invented data.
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
grp=(patientid>50); if mod(patientid,4)=0 then grp=.; cm=gender; if mod(patientid,13)=0 then cm=.; xa=age; if mod(patientid,11)=0 then xa=.;
output;
end;
drop bits;
run;
title 'BYMISS';
proc sort data=patients out=ps; by grp; run;
proc psmatch data=ps region=cs;
by grp;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
title 'CLASSMISS';
proc psmatch data=patients region=cs;
class drug gender cm;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
title 'ASSESSMISS';
proc psmatch data=patients region=cs;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(xa);
run;
title 'ID2';
proc psmatch data=patients region=cs;
class drug gender;
id patientid age;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
title 'UNSORTED';
proc psmatch data=patients region=cs;
by grp;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
