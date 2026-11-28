/* expect-rc: 1
 * STAT-QUANTLIFE-001: ALPHA= must lie between 0 and 1 (p.8332); SAS stops
 * the step with "ERROR: The parameter value 1.5 is not within the required
 * range of 0 and 1." A user error, not a gap. Invented data.
 */
data d;
input y c x;
datalines;
5 1 1
7 0 2
3 1 3
;
run;
proc quantlife data=d alpha=1.5 seed=1;
model y*c(0)=x;
run;
