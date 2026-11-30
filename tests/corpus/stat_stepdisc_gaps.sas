/* expect-rc: 2
 * STAT-STEPDISC-001: valid STEPDISC features owned by later tickets fail
 * visibly (D-009 rc 2) with no listing: METHOD=FORWARD and BACKWARD,
 * INCLUDE=, PR2ENTRY=, the SIMPLE display option, a TYPE=CORR-style input
 * data set (_TYPE_ variable without TYPE=), a TYPE=COV data set without the
 * N row of one level (only the TYPE=CSSCP messages are verified), and a
 * TYPE=CSSCP level without both its MEAN and CSSCP rows (message order not
 * verified).
 * Invented data.
 */
options nosyntaxcheck;
data nums; input g y1 y2 @@; datalines;
1 1 2 1 2 3 1 3 3 1 2 1 2 5 4 2 6 6 2 5 5 2 7 4 3 9 1 3 8 2 3 9 3 3 10 2
;
proc stepdisc data=nums method=forward; class g; var y1 y2; run;
proc stepdisc data=nums method=bw; class g; var y1 y2; run;
proc stepdisc data=nums include=1; class g; var y1 y2; run;
proc stepdisc data=nums pr2entry=0.1; class g; var y1 y2; run;
proc stepdisc data=nums simple; class g; var y1 y2; run;
data tc; set nums; length _type_ $8; _type_ = 'MEAN'; run;
proc stepdisc data=tc; class g; var y1 y2; run;
data tcov(type=cov);
  input g _type_ $ _name_ $ y1 y2;
  datalines;
1 N . 4 4
1 MEAN . 2 2.25
1 COV y1 0.5 0.25
1 COV y2 0.25 0.75
2 MEAN . 5.75 4.75
2 COV y1 0.75 0
2 COV y2 0 0.75
;
proc stepdisc data=tcov; class g; var y1 y2; run;
data tcm(type=csscp);
  input g _type_ $ _name_ $ y1 y2;
  datalines;
1 N . 4 4
1 MEAN . 2 2.25
1 CSSCP y1 2 1
1 CSSCP y2 1 2.75
2 N . 4 4
;
proc stepdisc data=tcm; class g; var y1 y2; run;
