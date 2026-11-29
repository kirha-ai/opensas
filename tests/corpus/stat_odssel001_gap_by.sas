/* STAT-ODSSEL-001 loud gap: GENMOD BY groups under an ODS EXCLUDE list.
   expect-rc: 2 (D-009 gap) */
data y; input g y x; datalines;
1 1 1
1 3 2
1 2 3
1 5 4
1 4 5
1 7 6
2 4 1
2 2 2
2 6 3
2 7 4
2 5 5
2 9 6
;
ods exclude ModelInfo;
proc genmod data=y; by g; model y = x; run;
