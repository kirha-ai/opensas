/* STAT-POWER-007: TWOSAMPLESURVIVAL TEST=LOGRANK, Lakatos normal
   approximation (S154 physical pp.7830-7842, formulas pp.7912-7915).
   First step: Example 96.6 (comparing two survival curves) exactly as the
   SAS 9.4 reference listing shows it (N per group 228 / 234). The others are
   a batched SAS 9.4 run of 2026-11-29 (titles removed): forward power with a
   varying group 2 loss time, SIDES=1/ALPHA=/NSUBINTERVAL= with default zero
   loss hazards, loss in both groups, NTOTAL= with a varying group 1 loss time,
   ACCRUALTIME=0 and mixed pair/DOLIST curve points; then a second batched
   run: TEST=GEHAN, TEST=TARONEWARE (N solve), GROUPMEDSURVTIMES= and
   REFSURVIVAL= with HAZARDRATIO=. */
proc power;
twosamplesurvival test=logrank
curve("Standard") = 5 : 0.5
curve("Proposed") = (1 to 5 by 1):(0.95 0.9 0.75 0.7 0.6)
groupsurvival = "Standard" | "Proposed"
accrualtime = 2
followuptime = 3
groupmedlosstimes = 10 | 20 5
power = 0.8
npergroup = .;
run;
proc power;
twosamplesurvival test=logrank
curve("Standard") = 5 : 0.5
curve("Proposed") = (1 to 5 by 1):(0.95 0.9 0.75 0.7 0.6)
groupsurvival = "Standard" | "Proposed"
accrualtime = 2 followuptime = 3
groupmedlosstimes = 10 | 20 5
npergroup = 228 power = .;
run;
proc power;
twosamplesurvival
curve("A") = 3:0.6
curve("B") = 1:0.9 2:0.8 3:0.72 4:0.66
groupsurvival = "A" | "B"
accrualtime = 1 followuptime = 3
sides = 1 alpha = 0.025 nsubinterval = 6
power = 0.9 npergroup = .;
run;
proc power;
twosamplesurvival
curve("A") = 3:0.6
curve("B") = 1:0.9 2:0.8 3:0.72 4:0.66
groupsurvival = "A" | "B"
accrualtime = 1 followuptime = 3
groupmedlosstimes = 8 | 12
npergroup = 100 power = .;
run;
proc power;
twosamplesurvival
curve("A") = 3:0.6
curve("B") = 1:0.9 2:0.8 3:0.72 4:0.66
groupsurvival = "A" | "B"
accrualtime = 1 followuptime = 3
sides=2
groupmedlosstimes = 8 9 | 12
power = 0.8 ntotal = .;
run;
proc power;
twosamplesurvival
curve("A") = 3:0.6
curve("B") = (1 2):(0.9 0.8) 3:0.72
groupsurvival = "A" | "B"
followuptime = 2 accrualtime = 0
npergroup = 50 power = .;
run;
proc power;
twosamplesurvival test=gehan
curve("A") = 3:0.6
curve("B") = 1:0.9 2:0.8 3:0.72 4:0.66
groupsurvival = "A" | "B"
accrualtime = 1 followuptime = 3
npergroup = 100 power = .;
run;
proc power;
twosamplesurvival test=taroneware
curve("A") = 3:0.6
curve("B") = 1:0.9 2:0.8 3:0.72 4:0.66
groupsurvival = "A" | "B"
accrualtime = 1 followuptime = 3
power = 0.8 npergroup = .;
run;
proc power;
twosamplesurvival
groupmedsurvtimes = 5 | 7
accrualtime = 3 followuptime = 3
npergroup = 100 power = .;
run;
proc power;
twosamplesurvival
curve("A") = 1:0.9 2:0.8 3:0.72 4:0.66
refsurvival = "A" hazardratio = 0.6
accrualtime = 1 followuptime = 3
npergroup = 100 power = .;
run;
