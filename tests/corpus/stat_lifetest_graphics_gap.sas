/* expect-rc: 2
 * STAT-LIFETEST-002: with ODS GRAPHICS ON, SAS draws the default survival
 * plot (PDF p. 5642); plots are not implemented (STAT-LIFETEST-010), so the
 * step fails visibly and lists no tables. The guide's Getting Started program
 * with PLOTS=(survival(atrisk) logsurv) is likewise a gap (PLOTS= option).
 * Invented data.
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
