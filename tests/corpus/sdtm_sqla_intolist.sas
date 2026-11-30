/* Capture min and max to two macro vars in one SELECT INTO.
   ISS-sqlintomod (GH#64): an unmodified target is NOT trimmed - SAS 9.4 writes
   each numeric through BEST8., so "&lo to &hi" is `      30 to       55` (the
   $20 cuts one of the 21 characters off the right; real SAS 9.4 run, 2026-11-30).
   The value is shown with PUT $CHAR20. rather than PROC PRINT, whose listing
   left-aligns a character value and would hide the leading blanks. */
data lb; input AVAL; datalines;
30
45
55
;
run;
proc sql noprint;
  select min(AVAL), max(AVAL) into :lo, :hi from lb;
quit;
data range;
  length s $20;
  s = "&lo to &hi";
run;
data _null_; set range; put "s=[" s $char20. "]"; run;
