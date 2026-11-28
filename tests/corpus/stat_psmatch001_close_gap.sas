/* expect-rc: 2
 * STAT-PSMATCH-001: valid requests next to the newly verified paths stay
 * visible D-009 gaps: a FORMAT statement together with OUTPUT (formats on
 * the OUT= variables are not SAS-checked) and data set options on DATA=.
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
