/* expect-rc: 2
 * STAT-PSMATCH-001: valid requests next to the newly verified paths stay
 * visible D-009 gaps: a FORMAT statement together with OUTPUT (formats on
 * the OUT= variables are not SAS-checked), data set options on DATA=, and
 * two controls tied (to rounding) for the nearest match: on the two subsets
 * below SAS's choice is not established (one SAS run took the later,
 * lower-PS control).
 * Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter;
title; footnote;
data s;
input t x;
datalines;
1 1
0 2
1 3
0 4
1 5
0 6
;
run;
proc psmatch data=s region=cs;
format x 5.1;
class t;
psmodel t(treated='1')=x;
match method=greedy(k=1);
assess lps;
output out(obs=match)=o1;
run;
proc psmatch data=s(where=(x>0)) region=cs;
class t;
psmodel t(treated='1')=x;
match method=greedy(k=1);
assess lps;
run;
data patients;
length bits $100;
bits='1000111111111110011110110000011000000011100111001010010000100010010110111111001111011101101110100000';
do patientid=1 to 100;
gender=mod(patientid,2);
age=30+mod(patientid*7,45);
bmi=20+mod(patientid,12);
drug=input(substr(bits,patientid,1),1.);
negage=-age; bmi10=bmi*10; big=age*1000; tiny=bmi/1000; nb=-bmi;
output;
end;
drop bits;
run;
data sub22_1; set patients; if patientid>22; run;
proc psmatch data=sub22_1 region=cs;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
data sub42_1; set patients; if patientid>42; run;
proc psmatch data=sub42_1 region=cs;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) caliper=0.5;
assess lps var=(age);
run;
