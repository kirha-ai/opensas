/* BUG-reportordergroupmix, corrected: PROC REPORT with an ORDER-usage var
   (region) and a GROUP-usage var (prod). SAS 9.4 does not create groups when
   a report has an ORDER column: prod acts as an ORDER variable, so every
   observation is its own row, ordered by region then prod, repeated values
   blank (SAS 9.4 run of this program). */
data d;
  input region $ prod $ sales;
  datalines;
West A 10
East B 5
West B 7
East A 3
West A 4
East B 6
East A 2
West B 1
;
run;

proc report data=d nowd;
  column region prod sales;
  define region / order;
  define prod   / group;
  define sales  / analysis sum;
run;
