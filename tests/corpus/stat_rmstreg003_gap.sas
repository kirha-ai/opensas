/* expect-rc: 2
 * STAT-RMSTREG-003: the first step (GLM g|h age: Type 3 tests of contained
 * effects) is now produced and matches a SAS 9.4 listing (STAT-RMSTREG-004,
 * equal marginal means without missing cells). The second step (h age(h)
 * with DESC, CLASS g unused by MODEL) stays a loud D-009 gap and prints
 * nothing (SAS prints it). Invented data.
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
class g h;
model time*status(0)=g|h age;
run;
title;
proc rmstreg data=d tau=4;
class g h / desc;
model time*status(0)=h age(h) / link=linear;
run;
