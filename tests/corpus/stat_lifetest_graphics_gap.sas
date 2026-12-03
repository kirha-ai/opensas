/* expect-rc: 2
 * STAT-LIFETEST-002, D-035: with ODS GRAPHICS ON, SAS draws the default
 * survival plot (PDF p. 5642; STAT-LIFETEST-010): the tables print as with
 * graphics off, the log warns and the run exits 2. The Getting Started
 * program with PLOTS=(survival(atrisk) logsurv) asks for plots by name and
 * stays an error with no listing. Invented data.
 */
ods graphics on;
data g;
input time status grp $;
datalines;
1 1 A
2 0 A
3 1 A
2 1 B
4 1 B
5 0 B
;
run;
proc lifetest data=g;
time time*status(0);
strata grp;
run;
proc lifetest data=g plots=(survival(atrisk) logsurv);
time time*status(0);
strata grp;
run;
ods graphics off;
