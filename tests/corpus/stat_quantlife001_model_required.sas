/* expect-rc: 1
 * STAT-QUANTLIFE-001: SAS stops a step without a MODEL statement with
 * "ERROR: A MODEL statement is required." Invented data.
 */
data d;
input y c k $;
datalines;
5 1 p
7 0 q
;
run;
proc quantlife data=d seed=1;
class k;
run;
