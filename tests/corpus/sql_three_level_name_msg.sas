/* NOTE-sqlqualtext: `work.t.v` is not a column reference: a column takes one
   qualifier. SAS 9.4 underlines the second period and prints "ERROR 22-322:
   Syntax error, expecting one of the following: a quoted string, !, !!, ..."
   and "ERROR 76-322: Syntax error, statement will be ignored." (the same in a
   WHERE clause), not "Unresolved reference to table/correlation name".
   expect-rc: 1 */
data t; x=1; v=3; run;
proc sql; select work.t.v from t; quit;
