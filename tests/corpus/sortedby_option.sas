/* GAP-sortedbyopt: the SORTEDBY= data set option (it was rejected as "not
   supported"). It asserts a sort record without looking at the rows. Every
   value below is that of a SAS 9.4M9 run:
   - CONTENTS prints Sortedby with Validated NO; OUT= has SORTED=0 with the
     SORTEDBY positions (negative for DESCENDING) and CHARSET=ASCII;
   - ATTRC(,'SORTEDBY') puts two blanks before an ascending key after the
     first (`g  x`, `DESCENDING g  x DESCENDING y`), also for a PROC SORT record;
   - PROC SORT whose BY list is the asserted record or its leading part sorts
     nothing (rows stay b a a), notes it, and the output keeps the input's
     record, still Validated NO — also for `data=a(sortedby=g)`; a longer or
     different BY list, NODUPKEY and PRESORTED sort for real (Validated YES);
   - PRESORTED notes whether the rows were in order;
   - the option replaces the record a procedure made (SORT OUT=, MEANS OUT=),
     works on a PROC SQL CREATE TABLE and in PROC DATASETS MODIFY, sees the
     names after RENAME=, and `_NULL_` leaves no record;
   - `select *` from such a table inherits the record with Validated NO;
     PROC APPEND removes it; a DATA step copy has none. */
options nodate nonumber;
data a;
  input g $ x y;
  datalines;
b 2 5
a 3 4
a 1 6
;
%macro info(d);
data _null_;
  id=open("&d"); s=attrc(id,'SORTEDBY'); rc=close(id);
  put "INFO &d [" s +(-1) "]";
run;
proc contents data=&d out=_o noprint; run;
data _null_; set _o; put "OUT &d " name= sorted= sortedby= charset= nodupkey=; run;
data _null_; set &d; put "ROW &d " g= x= y=; run;
%mend;
data d1(sortedby=g x); set a; run;
title 'asserted, two keys';
proc contents data=d1; run;
title;
%info(d1)
data d3(sortedby=descending G x descending y); set a; run;
title 'asserted, descending keys';
proc contents data=d3; run;
title 'short';
proc contents data=d3 short; run;
title;
%info(d3)
proc sort data=a out=t1; by g descending x y; run;
%info(t1)
/* trusted: BY list is the leading part of the asserted record */
proc sort data=d1 out=p1; by g; run;
title 'trusted copy';
proc contents data=p1; run;
title;
%info(p1)
/* trusted in place */
proc sort data=d1; by g x; run;
%info(d1)
/* trusted through the input option */
proc sort data=a(sortedby=g) out=p4; by g; run;
%info(p4)
/* sorted for real: longer BY list, other direction, NODUPKEY */
data e2(sortedby=g); set a; run;
proc sort data=e2 out=p2; by g x; run;
%info(p2)
proc sort data=e2 out=p3; by descending g; run;
%info(p3)
proc sort data=d1 out=n1 nodupkey; by g x; run;
%info(n1)
/* PRESORTED */
proc sort data=e2 out=p5 presorted; by g; run;
%info(p5)
proc sort data=p5 out=p6 presorted; by g; run;
%info(p6)
proc sort data=e2 presorted; by g; run;
proc sort data=e2 presorted; by g; run;
/* a validated record whose leading part is the BY list is kept */
proc sort data=a out=v0; by g x; run;
proc sort data=v0 out=v1; by g; run;
%info(v1)
/* the option replaces a procedure's record; other places it works */
proc sort data=a out=p9(sortedby=x); by g; run;
%info(p9)
proc means data=a noprint; class g; var x; output out=mo(sortedby=g) mean=m; run;
proc sql; create table q0(sortedby=x) as select * from a; quit;
data r1(sortedby=g2 rename=(g=g2)); set a; run;
data k1(sortedby=x) k2(sortedby=descending y); set a; run;
data z1(sortedby=_null_); set a; run;
proc datasets lib=work nolist; modify a(sortedby=g); quit;
title 'after MODIFY';
proc contents data=a; run;
title;
data _null_;
  length n $2 s $40;
  do n='mo','q0','r1','k1','k2','z1','a';
    id=open(n); s=attrc(id,'SORTEDBY'); rc=close(id);
    put 'INFO ' n '[' s +(-1) ']';
  end;
run;
/* inherited by SELECT *, removed by APPEND, not copied by a DATA step */
data f(sortedby=g); set t1; run;
proc sql; create table q1 as select * from f; quit;
%info(q1)
data c; set f; run;
data more; set t1; run;
proc append base=f data=more; run;
data _null_;
  length n $2 s $40;
  do n='c','f';
    id=open(n); s=attrc(id,'SORTEDBY'); rc=close(id);
    put 'INFO ' n '[' s +(-1) ']';
  end;
run;
