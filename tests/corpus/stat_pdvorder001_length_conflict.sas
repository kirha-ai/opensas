/* STAT-PDVORDER-001: a numeric LENGTH after a SET that brought the variable in
   as character stops the step (SAS 9.4 run 2026-11-29: `ERROR: Numeric length
   cannot be used with character variable c.`, 0 observations, rc nonzero).
   expect-rc: 1 */
data a; length c $5; i=1; c='abcde'; output; run;
data _null_; file print; put 'BEFORE CONFLICT'; run;
data s2b; set a; length c 4; put 's2b ran'; run;
