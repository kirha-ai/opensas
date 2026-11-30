/* expect-rc: 1
 * STAT-PSMATCH-001: empty and invalid inputs, checked against SAS 9.4 runs.
 * An input with no observations prints nothing and only notes it (rc 0 by
 * itself). A BY group whose treatment variable has one level gets "The
 * response variable is not a binary variable." with its BY note while the
 * other group is analysed (grp=0 listing below is the SAS listing). A
 * TREATED= value that is not a formatted level is an ERROR. rc 1 from the
 * ERRORs. Invented data.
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
agec=mod(patientid,3);
agem=(agec>0);
output;
end;
drop bits;
run;
proc format; value dn 0='No' 1='Yes'; run;
title 'EMPTY';
data empty; set patients; if 0; run;
proc psmatch data=empty region=cs;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
title 'BYEMPTYGRP';
data p3; set patients; if grp=1 and drug=0 then delete; run;
proc psmatch data=p3 region=cs;
by grp;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
title 'FMTTREAT2';
proc psmatch data=patients region=cs;
format drug dn.;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
