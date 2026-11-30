/* expect-rc: 2
 * STAT-SURVEYMEANS-001: a mean of 1e12 or more does not fit the D12.3
 * Mean cell (magnitudes up to 213425250 are verified in
 * stat_surveymeans_magnitude); the display is not settled, so the step
 * must fail visibly (D-009 gap). Invented data.
 */
data big;
input y;
datalines;
1234567890123
2345678901234
;
proc surveymeans data=big;
var y;
run;
