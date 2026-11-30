/* STAT-RMSTREG-004: CLASS PARAM=ORDINAL, POLY (numeric levels by value),
 * ORTHPOLY (also with NOINT), ORTHEFFECT, ORTHORDINAL, and individual
 * THERMOMETER / POLY on character and numeric variables, against a SAS 9.4
 * listing (invented data; design values, generated parameter names
 * POLYn/OPOLYn/OEFFn/OORDn, Type 3 tests and estimates).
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
title 'R1 ordinal';
proc rmstreg data=d tau=4; class k / param=ordinal; model time*status(0)=k age / link=linear; run;
title 'R2 poly';
proc rmstreg data=d tau=4; class k / param=poly; model time*status(0)=k / link=linear; run;
title 'R3 orthpoly';
proc rmstreg data=d tau=4; class k / param=orthpoly; model time*status(0)=k / link=linear; run;
title 'R4 ortheffect';
proc rmstreg data=d tau=4; class k / param=ortheffect; model time*status(0)=k / link=linear; run;
title 'R5 orthordinal';
proc rmstreg data=d tau=4; class k / param=orthordinal; model time*status(0)=k / link=linear; run;
title 'R7 thermometer char + poly char';
proc rmstreg data=d tau=4; class g(param=thermometer) h(param=poly); model time*status(0)=g h / link=linear; run;
title 'R12 orthpoly ref noint';
proc rmstreg data=d tau=4; class k / param=orthpoly; model time*status(0)=k / link=linear noint; run;
