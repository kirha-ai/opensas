/* NOTE-sqlselectaliasmsg: a select item alias without AS is a syntax error of
   the select list, and the message says so (it used to read "syntax error in
   the INTO clause"). SAS 9.4 underlines the alias (here `total`) and prints
   "ERROR 22-322: Syntax error, expecting one of the following: !, !!, &, *,
   **, +, ',', -, /, <, <=, <>, =, >, >=, ?, AND, AS, CONTAINS, ...", then sets
   NOEXEC; `x*2 y` and `x z` give the same error at `y` and `z`. opensas names
   the token and the SAS error number, not the token list. expect-rc: 1 */
data t; x=1; z=2; run;
proc sql; select x, sum(x) total, z from t; quit;
