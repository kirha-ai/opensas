/* GAP-sysccmacro — &SYSCC after macro-processor messages: an ERROR sets
   1012, a WARNING 4, a higher code is never lowered, %LET SYSCC= resets.
   expect-rc: 1 */
%let syscc=0;
%let c0=&syscc;
%put &nosuch_ref;
%let c1=&syscc;
%let x=%eval(a+1);
%let c2=&syscc;
%let syscc=0;
%let c3=&syscc;
%let syscc=5;
%put &nosuch_ref2;
%let c4=&syscc;
%let syscc=0;
%macro mm; %let y=%eval(b+1); %mend;
%mm
%let c5=&syscc;
%let syscc=0;
/* CAT-family either-type arguments: a parenthesized operand passes as the
   operand, the empty group is a missing value. */
data _null_;
  put "c0=&c0 c1=&c1 c2=&c2 c3=&c3 c4=&c4 c5=&c5";
  put "%sysfunc(cats(%str(%(%))))|%sysfunc(cats(%str(%(a%))))|%sysfunc(catx(-,%str(%(a%)),b))|%sysfunc(cats(%str(%(a b%))))|%sysfunc(cats(%str(%(%)),x))";
run;
%let syscc=0;
