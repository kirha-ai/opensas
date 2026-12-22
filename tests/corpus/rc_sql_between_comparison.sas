/* GAP-sqlupdatemore (SAS 9.4 run): `x between 1 and 5 = 0` is a syntax error
   (ERROR 22-322), the BETWEEN predicate is not an operand of a comparison.
   expect-rc: 1 */
data t; input x; datalines;
1
6
;
run;
proc sql; select x from t where x between 1 and 5 = 0; quit;
