/* STAT-POWER-005: valid SAS 9.4 that opensas does not implement yet.
   Every step must fail visibly and print no listing (SAS 9.4 behaviour from
   the batched run of 2026-11-29 is noted per group).
   expect-rc: 2 (each step is a recognized, unimplemented feature) */
options nosyntaxcheck;
/* 1-2: ONEWAYANOVA scenario lists; SAS prints an Index table (STAT-POWER-008/009) */
proc power; onewayanova contrast=(1 0 -1) (1 -1 0) groupmeans = (3 7 8) stddev = 4 npergroup = 20 power = .; run;
proc power; onewayanova groupmeans = (3 7 8) (3 5 8) stddev = 4 5 npergroup = 20 power = .; run;
/* 3: no error degrees of freedom; SAS prints Power . with Error = Invalid input (STAT-POWER-016) */
proc power; onewayanova groupmeans = (3 7 8) stddev = 4 npergroup = 1 power = .; run;
/* 4: a total that is not a multiple of the weight sum; SAS adjusts it (STAT-POWER-010) */
proc power; onewayanova groupmeans = (3 7 8) stddev = 4 ntotal = 61 power = .; run;
/* 5: the NFRACTIONAL total-sample-size table (shape not yet verified against SAS) */
proc power; onewayanova nfractional groupmeans = (3 7 8) stddev = 4 ntotal = . power = .9; run;
/* 6: PAIREDFREQ (McNemar test) */
proc power; pairedfreq dist=normal method=connor discproportions = 0.15 | 0.45 npairs = . power = .9; run;
