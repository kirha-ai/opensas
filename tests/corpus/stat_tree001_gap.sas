/* expect-rc: 2
 * STAT-TREE-001: valid PROC TREE requests outside the implemented OUT=
 * partition must fail visibly (D-009 gap) and create no data set: here the
 * default tree diagram (no NOPRINT; displayed output is STAT-TREE-005).
 * Invented data.
 */
options nodate nonumber nocenter;
title; footnote;
data t;
  length _name_ _parent_ $8;
  input _name_ $ _parent_ $ _ncl_ _height_;
  datalines;
a CL2 3 0
b CL2 3 0
c CL1 3 0
CL2 CL1 2 1
CL1 . 1 2
;
run;
proc tree data=t nclusters=2 out=o;
run;
proc print data=o; run;
