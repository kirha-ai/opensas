/* BUG-sysfuncescapedparen: a numeric or either-type %SYSFUNC argument with
   text left where an operator belongs (a `)` without its `(`, `a(b)`) is
   "ERROR: Required operator not found in expression: <text>" in SAS 9.4,
   yet a CAT-family argument still passes as text. Character arguments (the
   CATX separator, UPCASE) and `1+`, `(`, `a b` stay silent.
   expect-rc: 1 */
%let a = %sysfunc(catx(-,%str(%)),x));
%let b = %sysfunc(cats(%str(a%(b%))));
%let c = %sysfunc(catx(%str(%)),p,q));
%let d = %sysfunc(upcase(%str(%))));
%let e = %sysfunc(cats(1+,%str(%(),a b));
%let f = %sysfunc(sum(%str(%)),1));
data _null_;
  put "a=[&a] b=[&b] c=[&c] d=[&d] e=[&e] f=[&f]";
run;
