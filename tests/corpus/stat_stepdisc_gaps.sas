/* expect-rc: 2
 * STAT-STEPDISC-001: valid STEPDISC features owned by later tickets fail
 * visibly (D-009 rc 2) with no listing: METHOD=FORWARD and BACKWARD,
 * INCLUDE=, PR2ENTRY=, the SIMPLE display option, a TYPE=CORR-style input
 * data set (_TYPE_ variable without TYPE=), a TYPE=CSSCP data set without
 * a VAR statement, and a TYPE=CSSCP data set without within-class or pooled
 * CSSCP rows.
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
data tcs(type=csscp); set nums; length _type_ $8; _type_ = 'N'; run;
proc stepdisc data=tcs; class g; run;
data tcm(type=csscp);
  input g _type_ $ _name_ $ y1 y2;
  datalines;
1 N . 4 4
1 MEAN . 2 2.25
2 N . 4 4
2 MEAN . 5.75 4.75
;
proc stepdisc data=tcm; class g; var y1 y2; run;
