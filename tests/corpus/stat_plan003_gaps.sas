/* expect-rc: 2
 * STAT-PLAN-003: a PERM or COMB treatment with m above the lowest plot
 * factor's m fails visibly with no listing: SAS 9.4 does not restart such a
 * treatment per plot row (3 of 4 PERM under b=2 lists 1 2 / 3 1 / 2 4 /
 * 1 3) and that stream is not implemented (TREATMENTS: STAT-PLAN-004).
 */
options nosyntaxcheck;
proc plan seed=5; factors a=4 ordered b=2; treatments u=3 of 4 perm; run;
proc plan seed=5; factors a=4 ordered b=2; treatments u=3 of 5 comb; run;
