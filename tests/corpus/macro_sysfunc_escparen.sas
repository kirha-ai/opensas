/* BUG-sysfuncescapedparen: a parenthesis escaped as %( or %) inside a quoting
   function is data in a %SYSFUNC argument and in %EVAL: it neither nests nor
   closes the argument list. Values from SAS 9.4 runs:
   a=(-x b=(-x d=(a e=(-x f=(-x h=1 h2=3 u=A)B w=a)b v=2 */
%let a=%qsysfunc(catx(-,%str(%(),x));
%let b=%sysfunc(catx(-,%str(%(),x));
%let d=%sysfunc(cats(%str(%(),a));
%let e=%sysfunc(catx(-,%nrstr(%(),x));
%let p=%str(%();
%let f=%sysfunc(catx(-,&p,x));
%let h=%sysfunc(length(%str(%()));
%let h2=%sysfunc(length(%str(a%(b)));
%let u=%sysfunc(upcase(%str(a%)b)));
%let w=%sysfunc(catx(%str(%)),a,b));
%let v=%eval(1+%sysfunc(length(%str(%())));
data _null_;
  put "a=&a b=&b d=&d e=&e f=&f h=&h h2=&h2 u=&u w=&w v=&v";
run;
