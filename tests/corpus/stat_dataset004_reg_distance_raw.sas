/* STAT-DATASET-004: TYPE=DISTANCE is read only by CLUSTER and MODECLUS
 * (S154 p.10889). SAS 9.4 run: PROC REG on a TYPE=DISTANCE member reads the
 * rows as raw observations (no Number of Observations table; rows with a
 * missing value are dropped); expected listing tokens from that run. Hand
 * check: complete rows (a,b) = (3,0), (4,5), (6,7) give slope 10/26 and
 * SSE 0.82051. Invented data.
 */
ods graphics off;
data d1(type=distance); input a b c d; datalines;
0 . . .
3 0 . .
4 5 0 .
6 7 2 0
;
proc reg data=d1; model a=b; run; quit;
