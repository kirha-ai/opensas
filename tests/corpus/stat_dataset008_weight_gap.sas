/* expect-rc: 2
 * STAT-DATASET-008: TYPE=WEIGHT (S154 p. 10893) is the PROC CALIS weight
 * matrix for GLS/WLS/DWLS (OUTWGT= writes it, INWGT= reads it). A SAS 9.4
 * run shows OUTWGT= with METHOD=GLS writes TYPE=WEIGHT, member label
 * "Structural Equation Modeling by CALIS", rows WGTTYPE (_NAME_ GLS) and the
 * lower-triangle WGTCOV rows. The OUTWGT=/INWGT= options are owned by
 * STAT-CALIS-028 / STAT-CALIS-001; until then they fail visibly (D-009 gap),
 * never ignored. Invented data.
 */
data raw; input x z y @@; datalines;
1 1 4 2 1 6 3 2 7 4 1 9 5 3 13 6 2 12
;
proc calis data=raw outwgt=wg; path y <=== x z; run;
