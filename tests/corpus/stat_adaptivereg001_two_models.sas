/* expect-rc: 1
 * STAT-ADAPTIVEREG-001: "You must specify exactly one MODEL statement"
 * (Chapter 28, MODEL Statement). SAS stops the step with "ERROR: Only one
 * MODEL statement is allowed." Invented data.
 */
data d;
input x y;
datalines;
0.1 1.2
0.2 2.3
0.3 2.9
;
run;
proc adaptivereg data=d;
model y = x;
model y = x / nomiss;
run;
