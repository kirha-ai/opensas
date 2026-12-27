/* BUG-emptyoutput (SAS 9.4 runs): (1) PROC MEANS/SUMMARY OUTPUT OUT= of a
   0-obs input writes 0 rows; (2) ATTRC(,'SORTEDBY') returns the PROC SORT
   key list; (3) PROC SORT OUT=(rename=) keeps the sort record under the new
   name; (4) PROC PRINT of a 0-obs set prints no TITLE/FOOTNOTE (D-031);
   (5) OPTIONS NOMERROR silences the unresolved-call warning (exit stays 0);
   (6) PROC EXPORT without DBMS= takes .csv from the extension. */
data e; length g $1; x=1; stop; run;
proc means data=e noprint; var x; output out=m1 mean=mx; run;
proc summary data=e; var x; output out=m2 n=nx; run;
data s;
  input a b $ c;
  datalines;
2 y 1
1 x 2
2 x 3
;
run;
proc sort data=s out=s1; by a; run;
proc sort data=s out=s2(rename=(a=aa)); by a descending b; run;
proc sort data=s out=s3(keep=b c); by a; run;
data _null_;
  array n{4} $4 _temporary_ ('m1' 'm2' 's1' 's2');
  length sb $40;
  do i=1 to 4;
    id=open(n{i});
    sb=attrc(id,'SORTEDBY');
    nobs=attrn(id,'NOBS');
    put n{i}= nobs= sb=;
    rc=close(id);
  end;
  id=open('s3'); sb=attrc(id,'SORTEDBY'); put 's3 [' sb ']'; rc=close(id);
run;
title 'should not print';
footnote 'nor this';
proc print data=e; run;
title; footnote;
options nomerror;
%put %nosuchmac(1);
options merror;
filename ex "%sysfunc(pathname(work))/o.csv";
proc export data=s outfile="%sysfunc(pathname(work))/o.csv" replace; run;
data _null_; infile "%sysfunc(pathname(work))/o.csv"; input; put _infile_; run;
