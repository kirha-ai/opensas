/* BUG-sysccsteperr — a macro-quoted quotation mark is data, never a quote
   of the program: inside a string it is a character, outside every string
   it is an unrecognized symbol and the step fails (SAS 9.4: ERROR 200-322).
   It never pairs with a source quote, so `x=&open.text';` cannot silently
   read as x='text'. Paired quotes in %STR are ordinary quotes.
   expect-rc: 1 */
options nosyntaxcheck;
%let q=%str(%');
data _null_; length v $8; v=%str('abc'); put 'A ' v=; run;
data _null_; length v $8; v="&q.def"; put 'B ' v=; run;
data _null_; length v $8; v=&q.ghi&q; put 'C ' v=; run;
%let rc=&syserr;
data _null_; put "D syserr=&rc"; run;
%let open=%str(%');
data _null_; length x $8; x=&open.text'; put 'E ' x=; run;
