/* GAP-sortedbymore: sortedby= on an input data set does not vouch for the
   rows: a BY statement still checks them. Real SAS 9.4 M9: "ERROR: Data set
   WORK.A is not sorted in ascending sequence." for PROC MEANS (and FREQ,
   TRANSPOSE; a DATA step SET/MERGE with BY: "BY variables are not properly
   sorted").
   expect-rc: 1 */
data a; input g $ x; datalines;
b 1
a 2
c 3
a 4
;
proc sort data=a out=s; by g; run;
proc means data=a(sortedby=g) n; by g; var x; run;
