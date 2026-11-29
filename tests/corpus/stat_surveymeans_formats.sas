/* STAT-SURVEYMEANS-001: FORMAT statement and attached formats on
 * categorical variables (physical p.9924). Invented data. Expected listing:
 * SAS 9.4 output of this exact program (2026-11-29; blank lines at step
 * boundaries dropped). Levels are formatted values (a grouping format
 * merges values), in internal-value order (one two many).
 */
options nodate nonumber nocenter linesize=160;
proc format; value kf 1='one' 2='two' other='many'; value grp 1-2='low' 3-high='high'; value $gf 'a'='Alpha' 'b'='Beta'; run;
data fm; input k j g $ y; datalines;
1 1 a 3
2 2 b 4
3 3 a 5
2 4 b 6
1 3 a 2
;
title 'F1 format statement class';
proc surveymeans data=fm; var k j g y; class k j; format k kf. j grp. g $gf.; run;
data fm2; set fm; format k kf.; run;
title 'F2 attached format';
proc surveymeans data=fm2; var k; class k; run;
