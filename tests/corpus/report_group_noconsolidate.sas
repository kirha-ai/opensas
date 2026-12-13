/* PROC REPORT does not create groups when a GROUP report also has an ORDER or
   DISPLAY column (a character column without a DEFINE is DISPLAY): each GROUP
   variable then acts as an ORDER variable — one row per observation, repeated
   values blank — and SAS notes the DISPLAY column (SAS 9.4 runs, invented
   data). */
data d; input g $ tt $ v; datalines;
A x 1
B y 2
B y 3
B z 4
C x 5
;
run;
proc report data=d nowd; column g tt v; define g / group; run;
proc report data=d nowd; column g tt v; define g / group; define tt / order; run;
proc report data=d nowd; column g tt v; define g / group; define tt / group; define v / display; run;
proc report data=d nowd; column g tt v; define g / group; define tt / display; break after g / summarize; rbreak after / summarize; run;
proc report data=d nowd; column g v w; define g / group; define w / computed; compute w; w = v.sum * 2; endcomp; run;
