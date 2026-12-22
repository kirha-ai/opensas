/* BUG-missingrender: PROC SQL `||` accepts character operands only. SAS 9.4
   (SAS Studio) ERRORs "Concatenation (||) requires character operands." for
   numeric||char, char||numeric and numeric literal||char; the DATA step still
   converts numerics. Batch mode: the SQL error skips every later step.
   expect-rc: 1 */
data u; a=1; b='x'; run;
data _null_; set u; c = a || b; put c=; run;
proc sql; select b||b as c, put(a,2.)||b as d from u; quit;
proc sql; select a||b as c from u; quit;
proc print data=u; run;
