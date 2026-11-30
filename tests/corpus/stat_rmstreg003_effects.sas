/* STAT-RMSTREG-003: MODEL effects and options against a SAS 9.4 listing
 * (invented data): COVB and CORRB tables; NOFIT (listing stops after the
 * event/censored summary); a bar expansion age|h (age h age*h) and a
 * polynomial effect age*age, whose estimate prints as -0.0000.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data d;
input time status age g $ h;
datalines;
1.2 1 30 a 1
2.5 0 41 b 2
3.1 1 35 c 1
0.8 1 52 a 2
4.0 1 28 b 1
2.2 0 60 c 2
3.6 1 45 a 1
1.9 1 33 b 2
5.1 0 38 c 1
2.8 1 49 a 2
3.3 1 55 b 1
0.6 1 42 c 2
4.4 0 31 a 1
1.5 1 58 b 2
2.0 1 36 c 1
3.9 1 47 a 2
;
title;
proc rmstreg data=d tau=4;
model time*status(0)=age h / link=linear covb corrb;
run;
title;
proc rmstreg data=d tau=4;
model time*status(0)=age h / nofit;
run;
title;
proc rmstreg data=d tau=4;
model time*status(0)=age|h age*age / link=linear;
run;
