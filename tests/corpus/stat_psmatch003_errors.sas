/* expect-rc: 1
 * STAT-PSMATCH-003: invalid PSMODEL input, messages from one SAS 9.4 run
 * (no listing): an intercept-only model (indistinguishable scores), a
 * TREATED= value that is not a level, a character effect outside CLASS, a
 * treatment variable outside CLASS, a character WEIGHT= variable. Invented data.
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
title "C10 intercept only";
proc psmatch data=patients region=cs; class drug gender; psmodel drug(treated='1')=;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age bmi); run;
title "C17 bad treated";
proc psmatch data=patients region=cs; class drug gender; psmodel drug(treated='5')=gender age;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age); run;
title "C18 char not class";
proc psmatch data=patients region=cs; class drug gender; psmodel drug(treated='1')=grp age;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age); run;
title "C19 treat not class";
proc psmatch data=patients region=cs; class gender; psmodel drug(treated='1')=gender age;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age); run;
title "C22 weight char";
proc psmatch data=patients region=cs; class drug gender; psmodel drug(treated='1')=gender age / weight=grp;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age); run;
