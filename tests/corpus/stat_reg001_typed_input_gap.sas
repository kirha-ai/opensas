/* expect-rc: 2
 * STAT-REG-001: summary-input forms that are not implemented stay loud.
 * CODE on a TYPE=CORR set (SAS 9.4 writes scoring code from the moment fit;
 * STAT-REG-014) is a gap here; REWEIGHT, PAINT, PRINT ALL, SELECTION=, an
 * unknown FREQ/WEIGHT/ID variable, unequal N with BY groups and a SUMWGT
 * TYPE=SSCP set are pinned by the captured-diagnostics test in
 * src/stat/reg_resources_tests.zig and reg_typed.zig. A gap ends the run, so
 * only the first is exercised. Invented data.
 */
data a; input x y @@; datalines;
1 2 2 4 3 7 4 8 5 11
;
run;
proc corr data=a outp=c noprint; var x y; run;
proc reg data=c; model y = x; code; run; quit;
