/* STAT-RMSTREG-004: design matrix and Type 3 tests (p.8751) against a SAS
 * 9.4 listing (invented data): GLM g|h Type 3 tests of contained effects
 * (equal marginal means, no missing cells; closes that STAT-RMSTREG-003
 * gap), REF g|h with an unobserved cell (dependent column DF 0, joint
 * tests), GLM h age(h), GLM g*h alone with an unobserved cell (no
 * parameter for it), and GLM g|h with DESC.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data d;
input time status age g $ h;
k = 1*(g='a') + 2*(g='b') + 5*(g='c');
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
data d2; set d; if g='c' and h=2 then delete; run;
title 'R8 glm g|h full';
proc rmstreg data=d tau=4; class g h; model time*status(0)=g|h / link=linear; run;
title 'R10 ref g|h missing cell';
proc rmstreg data=d2 tau=4; class g h / param=ref; model time*status(0)=g|h / link=linear; run;
title 'R11 glm h age(h)';
proc rmstreg data=d tau=4; class h; model time*status(0)=h age(h) / link=linear; run;
title 'R13 glm g*h alone missing cell';
proc rmstreg data=d2 tau=4; class g h; model time*status(0)=g*h / link=linear; run;
title 'R14 glm g|h desc';
proc rmstreg data=d tau=4; class g h / desc; model time*status(0)=g|h / link=linear; run;
