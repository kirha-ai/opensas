/* expect-rc: 1
   STAT-NLIN-001: PROC NLIN MAXITER= reached before convergence (MAXITER=1 after a halved
   step, MAXITER=0): log WARNINGs, Estimation Summary (Not Converged),
   Subiterations rows, RPC from the full Gauss-Newton step.
   Expected: the listing of this program from a SAS 9.4 (SAS/STAT 15.4) run
   on 2026-11-29, title lines dropped. Data: the chapter's Getting Started
   enzyme sample or invented. */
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
proc nlin data=Enzyme maxiter=1;
parms theta1=100 theta2=0.5;
model Velocity = theta1*Concentration / (theta2 + Concentration);
run;
proc nlin data=Enzyme maxiter=0;
parms theta1=155 theta2=0.06;
model Velocity = theta1*Concentration / (theta2 + Concentration);
run;
