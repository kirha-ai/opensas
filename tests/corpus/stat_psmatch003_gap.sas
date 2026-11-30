/* expect-rc: 2
 * STAT-PSMATCH-003: loud gaps. Separated data (no finite ML estimates): SAS
 * 9.4 WARNs (text asserted) and then either stops with "The support region
 * does not exist." (complete separation, the treatment variable as its own
 * effect) or prints scores from its last iteration (quasi-complete
 * separation); opensas WARNs the same and stops with a gap. Also the @n bar
 * modifier, crossing after a nested effect and a CLASS variable nested in
 * CLASS (unverified), and a model (default TREATED=) whose greedy match
 * meets two exactly tied controls (tie rule unverified, STAT-PSMATCH-001
 * gap). Invented data.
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
data sep; do id=1 to 12; x=id; t=(id>6); z=mod(id,2); output; end; run;
title "C15 complete separation";
proc psmatch data=sep region=cs; class t; psmodel t(treated='1')=x;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(x); run;
data qsep; do id=1 to 12; x=(id>5); if id=6 then x=0; t=(id>6); if id in (5,6) then t=1-t; z=mod(id*5,7); output; end; run;
title "C16 quasi separation";
proc psmatch data=qsep region=cs; class t x; psmodel t(treated='1')=x z;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(z); run;
title "C20 treatment in effect";
proc psmatch data=patients region=cs; class drug gender; psmodel drug(treated='1')=gender drug age;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age); run;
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
%ps(C01 default treated, %str(drug=gender age bmi));
title "AT2";
proc psmatch data=patients region=cs; class drug gender; psmodel drug(treated='1')=gender|age|bmi@2;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age); run;
title "NESTCROSS";
proc psmatch data=patients region=cs; class drug gender grp; psmodel drug(treated='1')=age(gender)*bmi;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age); run;
title "CLASSNEST";
proc psmatch data=patients region=cs; class drug gender grp; psmodel drug(treated='1')=grp(gender) age;
match method=greedy(k=1) distance=lps caliper=0.5; assess lps var=(age); run;
