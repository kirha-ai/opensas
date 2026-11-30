/* STAT-DATASET-001: PROC CONTENTS OUT= exposes the data set TYPE= as TYPEMEM
 * (SAS 9.4 run: a PROC CORR OUTP= member gives TYPEMEM CORR, MEMNAME C) and
 * keeps SAS's creation order LIBNAME MEMNAME MEMLABEL TYPEMEM NAME TYPE
 * LENGTH VARNUM LABEL FORMAT ... (SAS 9.4 CONTENTS of the OUT= set). An
 * ordinary member has a blank TYPEMEM; a user type name is kept as given. Invented data.
 */
data raw; input x y @@; datalines;
1 2 2 3 3 5 4 4 5 7 6 6
;
proc corr data=raw outp=c noprint; var x y; run;
proc contents data=c out=co noprint; run;
proc contents data=raw out=ro noprint; run;
proc sort data=co; by varnum; run;
proc sort data=ro; by varnum; run;
data _null_;
  file print;
  set co ro;
  length tm $8; tm = coalescec(typemem, '(blank)');
  put libname= memname= tm= name= varnum=;
run;
data lab(type=mytyp); x = 1; label x = 'The x'; run;
proc contents data=work.lab out=lo(keep=typemem name label) noprint; run;
data _null_;
  file print;
  set lo;
  put typemem= name= label=;
run;
