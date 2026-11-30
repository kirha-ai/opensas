/* expect-rc: 2
 * STAT-DATASET-007: TYPE=TREE producers (S154 pp. 10892-10893): CLUSTER
 * OUTTREE= (STAT-CLUSTER-006) and VARCLUS OUTTREE= (STAT-VARCLUS-005) are not
 * implemented and fail visibly (D-009 gap) instead of writing a partial tree.
 * Invented data.
 */
data raw; input x y z; datalines;
1 4 1
2 6 1
3 7 2
4 9 1
5 13 3
;
proc cluster data=raw method=average outtree=t noprint; var x y; run;
