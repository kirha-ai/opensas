/* STRATA intervals of the TIME variable itself keep the survival times: the
 * interval number used to replace them, so each stratum listed estimates of
 * the interval numbers. Check the survival estimates and
 * the underestimation NOTE. Synthetic test data.
 */
data plotted;
input time status @@;
datalines;
0 0  0 1  1 0  2 1  2 1  2 0  2 0  3 0
4 1  5 0  5 0  1 1  3 1  3 0  6 1  8 0
;
run;
proc lifetest data=plotted;
time time*status(0);
strata time(3);
run;
