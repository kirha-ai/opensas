/* expect-rc: 2
 * STAT-PLS-001: valid PROC PLS requests owned by later tickets stay loud
 * D-009 gaps and print nothing: here CV=SPLIT (STAT-PLS-005). OUTPUT
 * (STAT-PLS-006), PLOTS=/ODS GRAPHICS (STAT-PLS-008), CLASS/EFFECT and MODEL
 * options (STAT-PLS-003), the other methods and scaling options
 * (STAT-PLS-004) are pinned in src/stat/pls_tests.zig through the captured
 * reporter. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data T;
input y x1 x2;
datalines;
1 1 2
3 2 1
2 3 5
4 4 3
6 5 4
;
proc pls data=T cv=split; model y = x1 x2; run;
