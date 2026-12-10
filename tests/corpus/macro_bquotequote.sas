/* BUG-bquotequote — which macro quoting functions mask paired quotation
   marks. %STR, %NRSTR, %QUOTE and %NRQUOTE leave 'abc' a quoted string;
   %BQUOTE, %NRBQUOTE, %SUPERQ and the Q functions mask every quote, so the
   result is a string of the program only inside "...", and outside one the
   step fails (SAS 9.4: ERROR 386-185 / 200-322, &SYSERR 1012). %UNQUOTE
   restores real quotes; macro comparisons still see the characters.
   expect-rc: 1 */
options nosyntaxcheck;
%let raw='abc';
%macro chk(tag, val);
  data _null_; length x $12; x=&val; put "&tag outside " x=; run;
  %global rc_&tag;
  %let rc_&tag=&syserr;
%mend;
%chk(str, %str('abc'))
%chk(nrstr, %nrstr('abc'))
%chk(quote, %quote('abc'))
%chk(nrquote, %nrquote('abc'))
%chk(bquote, %bquote('abc'))
%chk(nrbquote, %nrbquote('abc'))
%chk(superq, %superq(raw))
%chk(qupcase, %qupcase(&raw))
%chk(qsysfunc, %qsysfunc(cats('abc')))
%chk(unquote, %unquote(%bquote('abc')))
%let v=%bquote('abc');
%let n=%nrbquote(it's);
%macro cmp; %if &v='abc' %then eq; %else ne; %mend;
data _null_;
  length x y $12;
  x="&v"; y="a&n.b";
  put "inside " x= y= "%length(&v) %cmp";
  put "rc &rc_str &rc_nrstr &rc_quote &rc_nrquote &rc_bquote &rc_nrbquote &rc_superq &rc_qupcase &rc_qsysfunc &rc_unquote";
run;
