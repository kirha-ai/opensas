/* GAP-sortedbyopt: SORTEDBY= only asserts the order. A BY statement still
   checks the rows, on the asserted data set and through the input option
   alike (SAS 9.4M9 run: "ERROR: BY variables are not properly sorted on data
   set WORK.D2." for both). expect-rc: 1 */
data a;
  input g $ x;
  datalines;
b 2
a 1
;
data d2(sortedby=g); set a; run;
data _null_; set d2; by g; run;
