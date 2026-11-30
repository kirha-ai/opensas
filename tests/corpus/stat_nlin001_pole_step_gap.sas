/* expect-rc: 2
   STAT-NLIN-001 boundary: a Gauss-Newton step across a pole of the model (theta2 from 1 to
   below -Concentration); SAS takes steps plain halving does not reproduce.
   SAS 9.4 runs this program (2026-11-29); opensas cannot reproduce the
   listing, so the step must fail visibly (D-009 gap) and print nothing.
   Data: the chapter enzyme sample or invented. */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
data Enzyme;
input Concentration Velocity @@;
datalines;
0.26 124.7 0.30 126.9
0.48 135.9 0.50 137.6
0.54 139.6 0.68 141.1
0.82 142.8 1.14 147.6
1.28 149.8 1.38 149.4
1.80 153.9 2.30 152.5
2.44 154.5 2.48 154.7
;
proc nlin data=Enzyme method=gauss hougaard;
parms theta1=1 theta2=1;
model Velocity = theta1*Concentration / (theta2 + Concentration);
run;
