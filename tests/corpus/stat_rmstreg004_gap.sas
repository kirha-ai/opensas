/* expect-rc: 2
 * STAT-RMSTREG-004: CLASS PARAM=ORTHREF stays a loud D-009 gap and prints
 * nothing: SAS 9.4 prints a Gram-Schmidt residue (29E-17) for the
 * theoretical zero of the design in Class Level Information, which opensas
 * does not reproduce. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data d;
input time status k;
datalines;
1.2 1 1
2.5 0 2
3.1 1 5
0.8 1 1
4.0 1 2
2.2 0 5
3.6 1 1
1.9 1 2
;
title;
proc rmstreg data=d tau=4;
class k / param=orthref;
model time*status(0)=k / link=linear;
run;
