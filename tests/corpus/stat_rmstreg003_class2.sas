/* STAT-RMSTREG-003: CLASS layouts against a SAS 9.4 listing (invented
 * data): long class names and level labels under PARAM=REF and PARAM=GLM;
 * a single design column (REF=FIRST); a missing CLASS value drops the
 * observation (16 read, 15 used) under PARAM=EFFECT.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data d;
input time status age g $ h;
length grp $8;
grp=ifc(g='a','alpha',ifc(g='b','beta','gammaxyz'));
treatment=h;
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
class grp treatment / param=ref;
model time*status(0)=grp treatment age / link=linear;
run;
title;
proc rmstreg data=d tau=4;
class h / param=ref ref=first;
model time*status(0)=h / link=linear;
run;
title;
proc rmstreg data=d tau=4;
class grp treatment;
model time*status(0)=grp treatment / link=linear;
run;
title;
data m; set d; if _n_=3 then g=' '; run;
proc rmstreg data=m tau=4;
class g / param=effect;
model time*status(0)=g / link=linear;
run;
