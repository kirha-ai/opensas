/* expect-rc: 2
 * STAT-DATASET-001: PROC MIANALYZE is an S154 Table A.1 consumer of typed input;
 * a TYPE= override on DATA= whose typed read is not implemented must fail
 * visibly (D-009 gap), never be analysed silently as raw rows. Invented data.
 */
data raw; input x y z g @@; datalines;
1 2 3 1 2 3 5 1 3 5 4 1 4 4 7 2 5 7 6 2 6 6 9 2
;
proc mianalyze data=raw(type=corr); modeleffects x; run;
