/* BUG-macrounbalancedquote — a lone quote left in unquoted text by macro
   resolution (a CALL SYMPUT value `it's`, an unquoted %SYSFUNC/%UPCASE
   result) opens a string in SAS, which reads on past the statement for the
   closing quote and swallows the rest of the program. opensas reports a loud
   ERROR instead and the reference resolves to nothing. Where SAS treats the
   quote as data it stays valid: inside another "…" string, or masked by
   %SUPERQ/%BQUOTE/%NRBQUOTE/%QSYSFUNC/%QUPCASE. The open-code DATA step
   reference comes last: its step fails and later steps are skipped.
   expect-rc: 1 */
data _null_;
  call symput('q', "it's");
run;

data _null_;
  length t $8;
  put "&q";
  t = "%sysfunc(upcase(%superq(q)))";
  put t=;
run;

%let m1=%superq(q);
%let m2=%bquote(&q);
%let m3=%nrbquote(&q);
%let m4=%qsysfunc(upcase(%superq(q)));
%let m5=%qupcase(%superq(q));
data _null_;
  length v $8;
  v = symget('m1'); put 'superq: ' v;
  v = symget('m2'); put 'bquote: ' v;
  v = symget('m3'); put 'nrbquote: ' v;
  v = symget('m4'); put 'qsysfunc: ' v;
  v = symget('m5'); put 'qupcase: ' v;
run;

%let b1=&q;
%let b2=%sysfunc(upcase(%superq(q)));
%let b3=%upcase(%superq(q));
data _null_;
  length v $8;
  v = symget('b1'); if v = ' ' then put 'plain ref: empty';
  v = symget('b2'); if v = ' ' then put 'sysfunc: empty';
  v = symget('b3'); if v = ' ' then put 'upcase: empty';
run;

data _null_;
  y = &q;
  put 'never reached';
run;
