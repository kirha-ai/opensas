/* expect-rc: 1
 * STAT-PLAN-003: invalid FACTORS selections fail visibly with no listing.
 * Message texts are SAS 9.4's: m or n below 1 (negative, zero, 0.5) and an
 * initial-block value outside 1..n; a stray word after m is a syntax error.
 */
options nosyntaxcheck;
proc plan seed=5; factors a=-2; run;
proc plan seed=5; factors a=2 of 0; run;
proc plan seed=5; factors a=2 of -3; run;
proc plan seed=5; factors a=0.5; run;
proc plan seed=5; factors a=2 ordered b=3 of 5 cyclic (4 6 7); run;
proc plan seed=5; factors a=2 cyclic (0 1); run;
proc plan seed=5; factors a=2 bogus; run;
