/* GAP-comparemore: PROC COMPARE ID input out of ID order, without NOTSORTED.
   SAS merges by ID until it reads an observation out of order (within the BY
   group), warns "The data set ... is not sorted by the ID variables.
   Observations will be matched using NOTSORTED logic ..." and pairs the rest
   of the group one to one. Every case here reaches the end of the data
   without an ID mismatch (rc_compare_id_unsorted.sas has those). Values are
   those SAS 9.4 reports. */
%macro mk(ds, keys);
data &ds; length k 8; do k=&keys; v=k*10; output; end; run;
%mend;
%macro cmp(tag, bk, ck, id=id k);
%mk(_b, &bk) %mk(_c, &ck)
proc compare base=_b compare=_c out=_o outall noprint; &id; run;
%let s=&sysinfo;
data _null_; put "S &tag &s"; run;
data _null_; set _o; put "R &tag " _type_ _obs_ k= v=; run;
%mend;
%cmp(swap,  %str(2,1),     %str(1,2))
%cmp(swap2, %str(1,2),     %str(2,1))
%cmp(rev3,  %str(3,2,1),   %str(1,2,3))
%cmp(late3, %str(1,2,3),   %str(3,1,2))
%cmp(dup,   %str(1,1,2,1), %str(1,1,1,2))
%cmp(dup2,  %str(1,2,1),   %str(1,1,2))
%cmp(both,  %str(2,3,1),   %str(3,1,2))
%cmp(same,  %str(3,1,2),   %str(3,1,2))
%cmp(after, %str(1,3,2,4), %str(1,3,2,4,5))
%cmp(descu, %str(1,3,2),   %str(3,2,1), id=id descending k)
/* the switch to one-to-one pairing ends with its BY group */
data bb; input g k v; datalines;
1 2 20
1 1 10
2 1 10
2 2 20
;
data cc; input g k v; datalines;
1 1 10
1 2 20
2 2 20
2 3 30
;
proc compare base=bb compare=cc out=_o outall noprint; by g; id k; run;
%let s=&sysinfo;
data _null_; put "S bygrp &s"; run;
data _null_; set _o; put "R bygrp " _type_ _obs_ g= k= v=; run;
/* ID order is checked within a BY group only */
data bb2; input g k v; datalines;
1 5 50
2 1 10
;
proc compare base=bb2 compare=bb2 noprint; by g; id k; run;
%let s=&sysinfo;
data _null_; put "S bound &s"; run;
