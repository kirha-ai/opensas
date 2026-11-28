/*
 * STAT-CAUSALTRT-003: the reference case's first step (CLASS Gender as a PS
 * effect, PSMODEL Drug(ref=), MODEL Diabetes2(ref=) / DIST=BIN) without the
 * PPSMODEL option, which belongs to STAT-CAUSALTRT-009. Expected listing: the
 * SAS 9.4 reference listing of that step without its "Propensity Score Model
 * Estimates" page (PPSMODEL only adds that page).
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
%let syscc=0;
title; footnote;
ods _all_ close;
ods listing gpath="%sysfunc(pathname(work))";
ods graphics off;
proc datasets library=work kill nolist; quit;
ods path work.templat(update) sashelp.tmplmst(read);

data drugs; call streaminit(193); length Drug $6 Gender $1 Diabetes2 $3; do ID=1 to 200; Age=20+mod(id*7,45); BMI=20+mod(id,12); if mod(id,2) then Gender='F'; else Gender='M'; if rand('bernoulli',0.5) then Drug='Drug_A'; else Drug='Drug_B'; if rand('bernoulli',0.3+0.1*(Drug='Drug_A')) then Diabetes2='Yes'; else Diabetes2='No'; output; end; run;

proc causaltrt data=drugs method=ipwr;
class Gender;
psmodel Drug(ref='Drug_A') = Age Gender BMI;
model Diabetes2(ref='No') / dist = bin;
run;
