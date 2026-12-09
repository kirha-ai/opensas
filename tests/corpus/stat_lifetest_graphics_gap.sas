/* expect-rc: 2
 * STAT-LIFETEST-002, FEAT-graph-lifetestsurvival: with ODS GRAPHICS ON the
 * first step draws the default survival plot (PDF p. 5642) beside the tables
 * of graphics off. The Getting Started program with
 * PLOTS=(survival(atrisk) logsurv) asks for plots by name and stays an error
 * with no listing. Invented data.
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
