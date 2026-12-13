/* BUG-sysfuncescapedparen: a %SYSFUNC call without its closing `)` is
   "ERROR: Expected close parenthesis after macro function invocation not
   found." in SAS 9.4 and yields nothing. SAS takes the next token in place of
   the missing `)` and resumes after it (a `;` still ends the statement), so
   `[%sysfunc(cats(a,b)] tail` is `[ tail` and `cats(a,b) x y]` loses `x`.
   expect-rc: 1 */
%let a = %sysfunc(cats(%bquote(p(q),r));
%let b = [%sysfunc(cats(a,b)] tail;
%let c = [%sysfunc(cats(a,b) x y] tail;
%let d = [%sysfunc(cats(a,b),$5.] tail;
%let e = [%sysfunc(cats(a,b)
] tail;
data _null_;
  put "a=[&a] b=&b c=&c d=&d e=&e";
run;
