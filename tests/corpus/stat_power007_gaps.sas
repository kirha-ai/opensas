/* STAT-POWER-007: TWOSAMPLESURVIVAL parts that stay loud gaps (rc 2, no
   listing): TEST=GEHAN, HAZARDRATIO=, GROUPMEDLOSSTIMES= varying in both
   groups, and TWOSAMPLEWILCOXON with a parametric (non-ORDINAL)
   distribution.
   expect-rc: 2 */
options nosyntaxcheck;
proc power; twosamplesurvival test=gehan curve("A")=3:0.6 curve("B")=1:0.9 2:0.8 3:0.72 4:0.66 groupsurvival="A"|"B" accrualtime=1 followuptime=3 npergroup=50 power=.; run;
proc power; twosamplesurvival curve("A")=3:0.6 refsurvival="A" hazardratio=0.6 accrualtime=1 followuptime=3 npergroup=50 power=.; run;
proc power; twosamplesurvival curve("A")=3:0.6 curve("B")=1:0.9 2:0.8 3:0.72 4:0.66 groupsurvival="A"|"B" accrualtime=1 followuptime=3 groupmedlosstimes=8 9 | 12 13 npergroup=50 power=.; run;
proc power; twosamplewilcoxon vardist("A")=normal(0,1) vardist("B")=normal(0.5,1) variables="A"|"B" ntotal=100 power=.; run;
