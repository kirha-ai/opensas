/* PROC IMPORT without DBMS= takes the type from the extension, whatever its
   case: .csv is comma-delimited and .txt tab-delimited. */
proc import datafile="tests/corpus/includes/import_ext.CSV" out=c replace; run;
proc print data=c noobs; run;
proc import datafile="tests/corpus/includes/import_ext.TXT" out=t replace; run;
data _null_;
  set t;
  put a= bee=;
run;
