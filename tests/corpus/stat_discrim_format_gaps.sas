/* expect-rc: 2
 * STAT-DISCRIM-001 close-out 2: what stays a loud D-009 gap (rc 2, no
 * listing). A variable listed twice in VAR (SAS 9.4 run: kept twice, so
 * the pooled covariance matrix is singular, owned by the singular-matrix
 * gap). A formatted CLASS with a TYPE=CSSCP set (stat_discrim_typed.sas), a FORMAT for a VAR
 * variable, a format removal and a one-observation level with BY are
 * analysed since the combos slice (SAS 9.4 run; stat_discrim_combos.sas).
 * Invented data.
 */
options nosyntaxcheck;
data nums; input g y1 y2 @@; datalines;
1 1 2 1 2 3 1 3 3 1 2 1 2 5 4 2 6 6 2 5 5 2 7 4 3 9 1 3 8 2 3 9 3 3 10 2
;
proc discrim data=nums; class g; var y1 y1 y2; run;
