/* BUG-macrosinglequote — outside a "..." string, a single-quoted span masks
   & and % in every macro context, as in SAS statements: %LET values, %IF
   conditions, macro function, %SYSFUNC and macro call arguments, parameter
   defaults, %STR/%NRSTR/%QUOTE arguments. A stored '&t' is rescanned under
   the same rule: it stays text, except inside a "..." string, where single
   quotes are ordinary characters. %BQUOTE/%NRBQUOTE do not pair quotes and
   resolve. A quoted string is one operand in %EVAL / %IF. */
%let t=RESOLVED;
%macro m; MC%mend;
%let v1='&t';
%let v2="'&t'";
%let v3=%upcase('&t');
%let v4=%length('&t');
%let v5=%sysfunc(cats('&t',x));
%let v6=%substr(%str('&t'),2,2);
%let v7=%bquote('&t');
%let v8='%m';
%macro a(p); &p %mend;
%let v9=%a('&t');
%macro k(p='&t'); &p %mend;
%let v10=%k();
%macro c;
  %global v11 v12;
  %if '&t'='&t' %then %let v11=same; %else %let v11=differ;
  %if "&t John" = "RESOLVED John" %then %let v12=yes; %else %let v12=no;
%mend;
%c
%let v13=%eval('a & b' = 'a & b');
%let q=it%str(%')s;
%let v14='&q';
%let v15=%nrstr('&t');
data _null_;
  length s $40;
  s = symget('v1');  put 'v1  ' s;
  s = symget('v2');  put 'v2  ' s;
  s = symget('v3');  put 'v3  ' s;
  s = symget('v4');  put 'v4  ' s;
  s = symget('v5');  put 'v5  ' s;
  s = symget('v6');  put 'v6  ' s;
  s = symget('v7');  put 'v7  ' s;
  s = symget('v8');  put 'v8  ' s;
  s = symget('v9');  put 'v9  ' s;
  s = symget('v10'); put 'v10 ' s;
  s = symget('v11'); put 'v11 ' s;
  s = symget('v12'); put 'v12 ' s;
  s = symget('v13'); put 'v13 ' s;
  s = symget('v14'); put 'v14 ' s;
  s = "&v1";  put 'dq v1  ' s;
  s = "&v15"; put 'dq v15 ' s;
  s = &v1;    put 'sq v1  ' s;
  s = '&t %m'; put 'lit    ' s;
run;
%let t=CHANGED;
data _null_;
  length s $40;
  s = "&v1"; put 'late   ' s;
run;
