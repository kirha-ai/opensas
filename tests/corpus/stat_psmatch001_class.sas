/* expect-rc: 1
 * STAT-PSMATCH-001: DATA= and CLASS variants. Expected words are SAS 9.4
 * runs of these steps: a two-level DATA= name; repeated CLASS statements
 * (they accumulate: R3/R3B equal U3, unlike C3 with agec continuous); a
 * variable listed twice in CLASS; formatted CLASS variables (levels are
 * formatted values: F3, where the format merges agec 1 and 2, equals M2 on
 * the merged indicator); a formatted treatment variable whose TREATED= value
 * is the formatted level. The bmi-only tables check the eight-character
 * numeric columns (six decimals when no value is negative and |x| < 10).
 * rc 1 comes from the documented not-enough-controls WARNING. Invented data.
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
proc format; value gf 0='F' 1='M'; value dn 0='No' 1='Yes'; value ag 0='Z' 1='A' 2='A'; run;
title 'TWOLEVEL';
proc psmatch data=work.patients region=cs;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
title 'REPCLASS';
proc psmatch data=patients region=cs;
class drug;
class gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
title 'DUPCLASS';
proc psmatch data=patients region=cs;
class drug gender gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
title 'FMTCLASS';
proc psmatch data=patients region=cs;
format gender gf.;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
title 'FMTTREAT';
proc psmatch data=patients region=cs;
format drug dn.;
class drug gender;
psmodel drug(treated='Yes')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
title 'U3';
proc psmatch data=patients region=cs;
class drug agec;
psmodel drug(treated='1')=agec bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(bmi);
run;
title 'R3';
proc psmatch data=patients region=cs;
class drug;
class agec;
psmodel drug(treated='1')=agec bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(bmi);
run;
title 'R3B';
proc psmatch data=patients region=cs;
class agec;
class drug;
psmodel drug(treated='1')=agec bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(bmi);
run;
title 'C3';
proc psmatch data=patients region=cs;
class drug;
psmodel drug(treated='1')=agec bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(bmi);
run;
title 'F3';
proc psmatch data=patients region=cs;
format agec ag.;
class drug agec;
psmodel drug(treated='1')=agec bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(bmi);
run;
title 'M2';
proc psmatch data=patients region=cs;
class drug agem;
psmodel drug(treated='1')=agem bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(bmi);
run;
