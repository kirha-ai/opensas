/* expect-rc: 2
 * STAT-SURVEYMEANS-001: a mean of 1e5 or more. SAS 9.4 prints 213425 and a
 * standard error 50046 without decimals (reference run 2026-11-29); the
 * Mean / Std Error display rule for such magnitudes is not settled, so the
 * step must fail visibly (D-009 gap). Invented data.
 */
data big;
input y;
datalines;
123456
234567
345678
150000
;
proc surveymeans data=big;
var y;
run;
