/* expect-rc: 1
 * STAT-MI-001: PROC MI stops with an ERROR and prints nothing when no
 * observation is partially observed (every one complete, or complete plus
 * all-missing ones). Invented data. Expected
 * behaviour: SAS 9.4 run 2026-11-29 (ERROR "Each observation has analysis
 * variables either all missing or all observed in the data set.", no
 * listing).
 */
data C; input a b c @@; datalines;
1 1 3 -1 1 5 1 -1 2 -1 -1 7 1 1 4 -1 1 1 1 -1 9 -1 -1 6
;
run;
proc mi data=C seed=1 nimpute=0; em; var a c; run;
