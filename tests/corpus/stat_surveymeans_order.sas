/* STAT-SURVEYMEANS-001: ORDER= for categorical levels (physical p.9915).
 * ORDER=FORMATTED sorts formatted texts (many one two) and character values,
 * ORDER=DATA keeps first appearance, ORDER=INTERNAL (the default) the
 * internal values. Invented data. Expected listing: SAS 9.4 output of this
 * exact program (2026-11-29; blank lines at step boundaries dropped).
 */
options nodate nonumber nocenter linesize=160;
proc format; value kf 1='one' 2='two' other='many'; run;
data fm; input k j g $ y; datalines;
3 1 b 3
2 2 a 4
1 3 b 5
2 4 c 6
1 3 a 2
;
title 'O1 order formatted';
proc surveymeans data=fm order=formatted; var y k g; class k; format k kf.; run;
title 'O2 order data';
proc surveymeans data=fm order=data; var k g; class k; run;
title 'O3 order internal';
proc surveymeans data=fm order=internal; var k; class k; format k kf.; run;
