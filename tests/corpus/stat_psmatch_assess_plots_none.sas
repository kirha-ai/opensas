/* expect-rc: 1
 * GAP-defaultgraphaudit (D-035): ASSESS / PLOTS=NONE is the off switch of the
 * PROC PSMATCH standardized mean differences plot. SAS 9.4 ODS TRACE run
 * under ODS GRAPHICS ON: no StdDiffPlot, the same four tables. So there is no
 * missing-graph warning and the run does not exit 2; rc 1 comes from the
 * documented not-enough-controls WARNING. Treatment values are written out
 * as a bit string (invented data), as in stat_psmatch001_greedy.
 */
options nodate nonumber nocenter linesize=160;
title;
ods graphics on;
data patients;
length bits $100;
bits='1000111111111110011110110000011000000011100111001010010000100010010110111111001111011101101110100000';
do patientid=1 to 100;
gender=mod(patientid,2);
age=30+mod(patientid*7,45);
bmi=20+mod(patientid,12);
drug=input(substr(bits,patientid,1),1.);
output;
end;
drop bits;
run;
proc psmatch data=patients region=cs;
class drug gender;
psmodel drug(treated='1')=gender age bmi;
match method=greedy(k=1) distance=lps caliper=0.5;
assess lps var=(age bmi) / plots=none;
run;
