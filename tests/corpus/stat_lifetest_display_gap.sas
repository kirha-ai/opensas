/* expect-rc: 2
 * STAT-LIFETEST-002: display shapes without a SAS listing stay loud (D-009
 * gap) and print no partial analysis: survival times of 10000 or more.
 * Invented data.
 */
data big;
input time status grp $;
datalines;
12000 1 A
15000 0 A
21000 1 A
11000 1 B
18000 1 B
26000 0 B
;
run;
proc lifetest data=big;
time time*status(0);
strata grp;
run;
