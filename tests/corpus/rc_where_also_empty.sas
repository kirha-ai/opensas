/* GAP-comparemore: WHERE ALSO with no expression is SAS 9.4's "Syntax error
   while parsing WHERE clause."; the step does not run. expect-rc: 1 */
data a; x=1; run;
data _null_; put "before"; run;
proc print data=a; where x>0; where also; run;
