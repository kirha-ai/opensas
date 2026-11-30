/* STAT-PLAN-003: FACTORS selection types PERM and COMB (m alone and m OF n,
 * cycling after the last arrangement/combination, as outer or nested
 * factors, with the ORDERED option, a PERM treatment as in User's Guide
 * Example 93.6), CYCLIC increments taken modulo n (0, n, above n, negative),
 * truncated non-integer initial-block values and increments, the
 * "Initial Block / Increment" header wrapping, and an empty option list after
 * the slash. Expected listing: SAS 9.4 (SAS/STAT 15.4) runs of these exact
 * statements; the random factors also pin that PERM/COMB draw nothing.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
proc plan seed=1; factors a=6 ordered b=3 perm; run;
proc plan seed=1; factors a=8 ordered b=3 perm / ; run;
proc plan seed=1; factors a=3 ordered b=3 of 5 perm; run;
proc plan seed=1; factors a=14 ordered b=2 of 4 perm; run;
proc plan seed=1; factors a=8 ordered b=3 of 4 perm; run;
proc plan seed=1; factors a=11 ordered b=3 of 5 comb; run;
proc plan seed=1; factors a=2 ordered b=3 comb; run;
proc plan seed=1; factors a=4 ordered b=1 of 3 comb; run;
proc plan seed=1; factors a=3 ordered b=1 perm; run;
proc plan seed=27371; factors a=3 perm b=2; run;
proc plan seed=27371; factors a=2 of 4 comb b=2 of 3 comb; run;
proc plan seed=60359; factors Subject=24 Order=4 ordered; treatments Stimulus=4 perm; run;
proc plan seed=5; factors a=4 perm; run;
proc plan seed=99; factors a=2 b=2 perm c=2; run;
proc plan seed=99; factors a=2 ordered b=3 of 3 comb; run;
proc plan seed=99 ordered; factors a=2 b=3 perm; run;
proc plan seed=5; factors a=4 ordered b=2; treatments t=2 of 4 comb; run;
proc plan seed=5; factors a=2 ordered b=3 cyclic 0; run;
proc plan seed=5; factors a=3 ordered b=3 of 5 cyclic 7; run;
proc plan seed=1; factors a=2 ordered b=3 of 5 cyclic 5; run;
proc plan seed=1; factors a=3 ordered b=2 of 5 cyclic (2 4) 12; run;
proc plan seed=1; factors a=2 ordered b=2 of 4 cyclic (1.5 3); run;
proc plan seed=1; factors a=2 ordered b=2 of 4 cyclic 1.5; run;
proc plan seed=5; factors a=2 ordered b=3 cyclic -1; run;
proc plan seed=5; factors a=2 ordered b=6 cyclic (1 2 3 4 5 6); run;
proc plan seed=5; factors a=2 ordered b=5 cyclic; run;
