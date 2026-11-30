/* expect-rc: 1
 * STAT-BCHOICE-001: documented invalid PROC BCHOICE settings stop the step
 * (Chapter 30 Table 30.2 ranges: INF= between 1E10 and 1E27, TARGACCEPT=
 * between 0.01 and 0.99, TUNEWT= between 0 and 1), as do an unknown option,
 * a missing MODEL statement and an unsorted BY variable. Nothing is listed.
 * Invented data.
 */
options nosyntaxcheck;
data choice;
input g set y price;
datalines;
2 1 1 0.5
2 1 0 1.5
1 2 0 0.7
1 2 1 1.1
;
run;
proc bchoice data=choice inf=1e5;
class set;
model y = price / choiceset=(set);
run;
proc bchoice data=choice targaccept=0.995;
class set;
model y = price / choiceset=(set);
run;
proc bchoice data=choice tunewt=1.5;
class set;
model y = price / choiceset=(set);
run;
proc bchoice data=choice order=data;
class set;
model y = price / choiceset=(set);
run;
proc bchoice data=choice;
class set;
run;
proc bchoice data=choice;
by g;
class set;
model y = price / choiceset=(set);
run;
