/* PROC REPORT ORDER=FREQ and ORDER=DATA (SAS 9.4 runs, invented data):
   ORDER=FREQ sequences levels by ASCENDING frequency, ties in formatted order;
   with DESCENDING by descending frequency, ties still ascending; ORDER=DATA by
   first appearance. Both work on GROUP and on ORDER variables. */
data d; input g $ v; datalines;
C 5
B 2
A 1
B 3
C 6
B 4
D 7
;
run;
proc report data=d nowd; column g v; define g / group order=freq; run;
proc report data=d nowd; column g v; define g / group order=freq descending; run;
proc report data=d nowd; column g v; define g / order order=freq; run;
proc report data=d nowd; column g v; define g / order order=freq descending; rbreak after / summarize; run;
proc report data=d nowd; column g v; define g / group order=data; run;
proc report data=d nowd; column g v; define g / order order=data; break after g / summarize; run;
