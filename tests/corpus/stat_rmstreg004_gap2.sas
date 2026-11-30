/* expect-rc: 2
 * STAT-RMSTREG-004: a Class Level Information table that mixes a tabulated
 * coding (PARAM=POLY) with REF coding has no verified layout and stays a
 * loud D-009 gap that prints nothing. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data d;
input time status k h;
datalines;
1.2 1 1 1
2.5 0 2 2
3.1 1 5 1
0.8 1 1 2
4.0 1 2 1
2.2 0 5 2
3.6 1 1 1
1.9 1 2 2
;
title;
proc rmstreg data=d tau=4;
class k(param=poly) h(param=ref);
model time*status(0)=k h / link=linear;
run;
