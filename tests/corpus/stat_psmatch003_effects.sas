/* expect-rc: 1
 * STAT-PSMATCH-003: PSMODEL forms. Expected words are one SAS 9.4 run of
 * these steps: TREATED=LAST/FIRST, crossed,
 * nested (age(gender), bmi(grp)), a non-hierarchical gender*bmi and
 * grp*gender (they fix EFFECT coding: GLM or reference coding give other
 * scores), bar
 * gender|age, a three-level CLASS covariate with its interaction,
 * polynomial age*age, / WEIGHT= (positive; and missing, zero and negative
 * weights, which keep the observation but leave it out of the fit), a
 * formatted treatment without TREATED= (default FIRST = first formatted
 * value 'A' of 0='Z' 1='A'), and a
 * repeated effect (accepted). rc 1 comes from the documented
 * not-enough-controls WARNING. Invented data.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods graphics off;
data patients;
call streaminit(419);
do patientid=1 to 100;
gender=mod(patientid,2);
age=30+mod(patientid*7,45);
bmi=20+mod(patientid,12);
drug=rand('bernoulli',0.5);
grp=substr('abc',1+mod(patientid,3),1);
w=1+mod(patientid,3);
output;
end;
run;
%macro ps(t, model, extra=);
title "&t";
proc psmatch data=patients region=cs;
class drug gender grp;
&extra
psmodel &model;
match method=greedy(k=1) distance=lps caliper=0.5;
assess lps var=(age bmi);
run;
%mend;
%ps(C02 treated=last, %str(drug(treated=last)=gender age bmi));
%ps(C03 treated=first interaction, %str(drug(treated=first)=gender age gender*age bmi));
%ps(C04 nested, %str(drug(treated='1')=age(gender) bmi));
%ps(C05 interaction no main, %str(drug(treated='1')=gender*bmi age));
%ps(C06 bar, %str(drug(treated='1')=gender|age bmi));
%ps(C07 grp 3 levels, %str(drug(treated='1')=grp age grp*age bmi));
%ps(C08 polynomial, %str(drug(treated='1')=age age*age bmi));
%ps(C09 weight, %str(drug(treated='1')=gender age bmi / weight=w));
%ps(C11 grp*gender only, %str(drug(treated='1')=grp*gender age));
%ps(C12 nested cont, %str(drug(treated='1')=bmi(grp) age));
proc format; value dfmt 0='Z' 1='A'; run;
%ps(C13 formatted first, %str(drug=gender age bmi), extra=%str(format drug dfmt.;));
data pw; set patients; if patientid in (3,10) then w=.; if patientid in (4,11) then w=0; if patientid=5 then w=-1; run;
title "C14 weight missing zero negative";
proc psmatch data=pw region=cs;
class drug gender; psmodel drug(treated='1')=gender age bmi / weight=w;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age bmi); run;
title "C21 repeated effect";
proc psmatch data=patients region=cs; class drug gender; psmodel drug(treated='1')=gender age age;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age); run;
