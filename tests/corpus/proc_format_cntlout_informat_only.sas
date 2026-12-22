/* GAP-missingrest: CNTLOUT= of a catalog with one informat and no text
   label. Real SAS 9.4 M9: LABEL is 40 long, a number BEST40. right-aligned,
   a missing result written from column 25; START is as long as its longest
   value (9 for **OTHER**). */
proc format; invalue t 'a'=123456789 'b'=2 other=.B; run;
proc format cntlout=c; run;
data _null_; set c;
  l=vlength(label); s=vlength(start);
  put fmtname $8. '|' start $char10. '|' end $char10. '|' label $char42. '|' l= s= min max default length fuzz '|' type $1. sexcl $1. eexcl $1. '|' hlo $8. '|';
run;
