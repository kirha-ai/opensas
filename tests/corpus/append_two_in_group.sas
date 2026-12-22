/* GAP-appendmsgs: two PROC APPEND statements in one RUN group, each with a
   where= on DATA=, both run (real SAS: BASE= ends with obs 0, 1, 2). */
data d; x=1; y='a'; output; x=2; y='b'; output; run;
data b; x=0; y='z'; run;
proc append base=b data=d(where=(x=1)); proc append base=b data=d(where=(x=2)); run;
proc print data=b; run;
