/* expect-rc: 2
 * PROC BOXPLOT without ODS GRAPHICS ON asks for traditional graphics, which
 * are not implemented: a D-009 gap. The TYPE= override on DATA= is not the
 * reason: SAS 9.4 reads such input as raw observations without a message,
 * and so does opensas under ODS GRAPHICS ON (src/stat/boxplot_tests.zig).
 * Invented data.
 */
data raw; input x y z g @@; datalines;
1 2 3 1 2 3 5 1 3 5 4 1 4 4 7 2 5 7 6 2 6 6 9 2
;
proc boxplot data=raw(type=corr); plot y*g; run;
