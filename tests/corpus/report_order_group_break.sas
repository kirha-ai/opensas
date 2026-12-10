/* QA tick205, corrected: an ORDER var (region) with a GROUP var (prod) and
   BREAK AFTER / RBREAK SUMMARIZE. SAS 9.4 does not create groups when a report
   has an ORDER column, so prod acts as an ORDER variable: one row per
   observation ordered by region then prod, repeated values blank; the break
   line shows the region with its subtotal (East 16, West 22) and the grand
   total is 38 (SAS 9.4 run of this program). */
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
  break after region / summarize;
  rbreak after / summarize;
run;
