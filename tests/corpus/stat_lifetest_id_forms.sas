/* STAT-LIFETEST-001: ID column forms: a numeric ID (right-aligned, 8 wide), a $12 character ID (as wide as its length),
 * two ID variables (numeric columns listed before character ones), ID after a FREQ column (FREQ truncates 0.5 to 0 and
 * drops it, with the listing NOTE); the title centres over the wider table.
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (reference run, 2026-11-29), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data d;
length lid $12;
input time status f id $ nid lid $;
datalines;
1 1 0.5 a1 1 alpha_long_1
2 0 1.5 a2 2 beta_long_22
2 1 2.5 a3 3 gamma_3
4 1 1 a4 4 delta_44444
5 0 1.25 a5 5 eps
1 0 2 b1 6 zeta_long_66
3 1 0.75 b2 7 eta
4 1 1 b3 8 theta_8
6 0 2 b4 9 iota_99999
7 1 1 b5 10 kappa
3 1 1 b6 11 lam
;
run;
title 'numeric ID';
proc lifetest data=d; time time*status(0); id nid; run;
title 'character ID of length 12';
proc lifetest data=d; time time*status(0); id lid; run;
title 'two ID variables';
proc lifetest data=d; time time*status(0); id id nid; run;
title 'ID with FREQ';
proc lifetest data=d; time time*status(0); id id; freq f; run;
