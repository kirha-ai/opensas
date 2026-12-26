/* GAP-sortedbymore. Real SAS 9.4 M9 (SAS Studio):
   - sortedby=g / nodupkey (and / noduprec, / ascii) is accepted and PROC
     CONTENTS lists the word under "Collating Sequence"; PROC SORT does not
     trust such a record, it sorts (no "already sorted" NOTE);
   - PROC SORT PRESORTED with NODUPKEY: a sorted input with a duplicate key
     is "not in sorted order" and is sorted and deduplicated (DUPOUT= gets
     the deleted row); PRESORTED NODUPRECS over a sorted input without a
     duplicate record is verified and copied;
   - sortedby= on an input data set changes nothing for PROC PRINT, and a
     DATA step with several outputs records it per output. */
data a; input g $ x; datalines;
b 1
a 2
c 3
a 4
;
proc sort data=a out=s; by g; run;
data n(sortedby=g / nodupkey); set s; run;
proc contents data=n; run;
data n2(sortedby=g x / ascii); set s; run;
proc contents data=n2; run;
data n3(sortedby=g / noduprec); set s; run;
proc contents data=n3; run;
proc sort data=n nodupkey out=o1; by g; run;
proc print data=o1; run;
proc sort data=n out=o2; by g; run;
proc sort data=s out=o3 presorted nodupkey; by g; run;
proc print data=o3; run;
proc contents data=o3; run;
proc sort data=a out=o4 presorted nodupkey; by g; run;
proc print data=o4; run;
proc sort data=s out=o5 presorted noduprecs; by g; run;
proc print data=o5; run;
proc sort data=s out=o6 presorted nodupkey dupout=dd; by g; run;
proc print data=dd; run;
proc print data=a(sortedby=g); run;
data p1(sortedby=g) p2 p3(sortedby=x); set s; run;
proc contents data=p1; run;
proc contents data=p2; run;
proc contents data=p3; run;
