/* expect-rc: 2
 * Under ODS GRAPHICS ON, SAS 9.4 draws a default graph here (ODS TRACE run:
 * SummaryPanel per BY group) that opensas does not
 * draw: the tables print and the run ends with 2 (D-035).
 * STAT-SURVEYMEANS-001: PROC SURVEYMEANS two BY groups with identical inputs give identical per-group listings.
 * Data: the published ice cream spending sample of the SAS/STAT 15.4 User's
 * Guide, chapter 121 "Getting Started". Expected text: SAS reference listing
 * (procedure tables identical; page spacing and PROC PRINT column spacing
 * follow the opensas listing conventions).
 */
options nodate nonumber nocenter linesize=160;
data IceCream;
input Grade Spending @@;
if (Spending < 10) then Group='less';
else Group='more';
datalines;
7 7 7 7 8 12 9 10 7 1 7 10 7 3 8 20 8 19 7 2
7 2 9 15 8 16 7 6 7 6 7 6 9 15 8 17 8 14 9 8
9 8 9 7 7 3 7 12 7 4 9 14 8 18 9 9 7 2 7 1
7 4 7 11 9 8 8 10 8 13 7 2 9 6 9 11 7 2 7 9
;
ods graphics on;
title1 'Analysis of Ice Cream Spending';
title2 'Simple Random Sample Design';
data _oracle_input; set IceCream; do _oracle_by=1 to 2; output; end; run;
proc sort data=_oracle_input; by _oracle_by; run;
proc surveymeans data=_oracle_input total=4000;
by _oracle_by;
var Spending Group;
run;
data StudentTotals;
input Grade _total_;
datalines;
7 1824
8 1025
9 1151
;
data IceCream;
set IceCream;
if Grade=7 then Prob=20/1824;
if Grade=8 then Prob=9/1025;
if Grade=9 then Prob=11/1151;
Weight=1/Prob;
run;
title1 'Analysis of Ice Cream Spending';
title2 'Stratified Sample Design';
proc surveymeans data=IceCream total=StudentTotals;
stratum Grade / list;
var Spending Group;
weight Weight;
run;
title1 'Analysis of Ice Cream Spending';
title2 'Stratified Sample Design';
proc surveymeans data=IceCream total=StudentTotals;
stratum Grade / list;
var Spending Group;
weight Weight;
ods output Statistics=MyStat;
run;
ods output Statistics=MyStat;
proc print data=MyStat;
run;
