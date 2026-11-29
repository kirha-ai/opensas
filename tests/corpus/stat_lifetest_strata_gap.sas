/* expect-rc: 2
 * STAT-LIFETEST-001: several STRATA variables whose display order (numeric
 * variables first) differs from the statement order have no SAS listing
 * for the stratum page heading; the step fails visibly (D-009 gap) and
 * prints nothing. Interval lists beside other variables or with empty or
 * missing intervals, strata without events, fractional FREQ values,
 * formatted ID variables and options on a repeated FREQ are gap cases of the STAT-LIFETEST-001
 * unit tests in src/stat/lifetest_tests.zig.
 * Invented data.
 */
proc format; value Rx 1='Drug X' 0='Placebo'; run;
data d;
input time status grp sex $ age n;
format grp Rx.;
datalines;
1 1 1 F 3 2
2 0 1 M 6 1
2 1 1 F 7 1
4 1 1 M 2 3
5 0 1 F 9 1
1 0 0 M 4 2
3 1 0 F 5 1
4 1 0 M 8 1
6 0 0 F 1 2
7 1 0 M 10 1
;
run;
proc lifetest data=d; time time*status(0); strata sex grp; run;
