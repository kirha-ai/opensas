/* GAP-scanmore: a quotation mark among SCANQ's delimiters is an ERROR in SAS 9.4
   ("a quotation mark was found within the string of delimiters"); the result is
   blank and _ERROR_ is 1. Batch mode: the error stops the program, later steps
   are skipped (SAS Studio carries on; that is run mode, not the function).
   expect-rc: 1 */
data _null_;
  length w $20;
  w = scanq('a "b c" d', 2, ' ');
  put w=;
  w = scanq('a "b c" d', 2, ' "');
  put w=;
run;
data _null_; put 'not reached'; run;
