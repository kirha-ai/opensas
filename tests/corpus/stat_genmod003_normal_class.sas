/* STAT-GENMOD-003: a CLASS main effect in the Normal model (GLM
   parameterization, identity link; SAS/STAT 15.4 ch.51 CLASS and MODEL
   statements). Data: published SAS/STAT Example 51.1 (drug data). The
   expected listing is the SAS 9.4 (SAS/STAT 15.4) output of this same step,
   captured 2026-11-29 with real SAS. Nothing is regenerated from opensas. */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data drug;
input drug$ x r n @@;
datalines;
A .1 1 10 A .23 2 12 A .67 1 9
B .2 3 13 B .3 4 15 B .45 5 16 B .78 5 13
C .04 0 10 C .15 0 11 C .56 1 12 C .7 2 12
D .34 5 10 D .6 5 9 D .7 8 10
E .2 12 20 E .34 15 20 E .56 13 15 E .8 17 20
;
title 'Q11 normal class';
proc genmod data=drug; class drug; model x = drug; run;
