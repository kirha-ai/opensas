/* expect-rc: 1
 * STAT-BGLIMM-001: documented invalid PROC BGLIMM input stops the step with
 * the SAS 9.4 diagnostics (live probes 2026-11-28): NMC=0 and NBI=-1 below
 * their minimum, an unknown MISSING= keyword, an unknown option, a missing
 * MODEL statement, a FREQ statement, an empty input data set and an
 * unsorted BY variable. Nothing is listed. Invented data.
 */
options nosyntaxcheck;
data trial;
input g center grp $ n events;
datalines;
1 1 A 20 5
1 1 B 21 9
2 2 A 18 4
2 2 B 19 7
;
run;
proc bglimm data=trial nmc=0; class grp; model events/n = grp; run;
proc bglimm data=trial nbi=-1; class grp; model events/n = grp; run;
proc bglimm data=trial missing=foo; class grp; model events/n = grp; run;
proc bglimm data=trial order=data; class grp; model events/n = grp; run;
proc bglimm data=trial; class grp; run;
proc bglimm data=trial; class grp; freq n; model events/n = grp; run;
data none; set trial; if 0; run;
proc bglimm data=none; class grp; model events/n = grp; run;
proc bglimm data=trial; by descending g; class grp; model events/n = grp; run;
