/* BUG-sqlintomacrotiming (GH#129): PROC SQL runs each statement as it is read,
   so the macro variables of a SELECT ... INTO exist for the rest of the SAME
   step. Every %PUT value and listing below was confirmed with SAS 9.4.
   Before the fix the references resolved to the value from before the step
   (T1 wrote "inside: 99"; T6 never left its loop). Invented data. */
options nodate nonumber nocenter;
data a; x=1; output; x=2; output; run;
data b; length nm $8; nm='alpha'; v=10; output; nm='beta'; v=20; output; nm='gamma'; v=30; output; run;
data e; x=1; stop; run;

/* T1: the reported shape, inside a macro, NOPRINT */
%macro t1; %local n; %let n=99;
proc sql noprint; select count(*) into :n trimmed from a; %put T1 inside: &n; quit;
%put T1 after: &n; %mend; %t1

/* T2: open code, print variant, reference in the middle of a statement */
%let m=77;
title 'T2';
proc sql;
select count(*) as cnt into :m trimmed from a;
select x from a where x < &m;
%put T2 inside: &m sqlobs=&sqlobs;
quit;
%put T2 after: &m;

/* T3: SEPARATED BY and a range */
%let lst=old; %let r1=o1; %let r2=o2; %let r3=o3;
proc sql noprint;
select nm into :lst separated by '|' from b order by nm;
%put T3 lst=&lst;
select nm into :r1-:r3 from b order by nm desc;
%put T3 r1=&r1 r2=&r2 r3=&r3 sqlobs=&sqlobs;
quit;
%put T3 after: lst=&lst r1=&r1 r3=&r3;

/* T4: several SELECT INTO statements with %PUT between */
%let c1=x; %let c2=y; %let s=z;
proc sql noprint;
select count(*) into :c1 trimmed from a;
%put T4 first: c1=&c1 c2=&c2;
select count(*), sum(v) into :c2 trimmed, :s trimmed from b;
%put T4 second: c1=&c1 c2=&c2 s=&s;
select max(v) into :s trimmed from b where v < &s;
%put T4 third: s=&s;
quit;

/* T5: %IF on the value inside the step */
%macro t5(ds); %local n; %let n=0;
proc sql noprint;
select count(*) into :n trimmed from &ds;
%if &n > 0 %then %do;
  create table t5_&ds as select * from &ds;
  %put T5 &ds: created with n=&n;
%end;
%else %put T5 &ds: skipped n=&n;
quit;
%mend;
%t5(a) %t5(e)
%put T5 exist: a=%sysfunc(exist(t5_a)) e=%sysfunc(exist(t5_e));

/* T6: %DO %WHILE driven by the value */
%macro t6; %local lim n; %let lim=30; %let n=1;
proc sql noprint;
%do %while(&n > 0);
  select count(*), max(v) into :n trimmed, :lim trimmed from b where v < &lim;
  %put T6 loop: n=&n lim=&lim;
%end;
quit;
%put T6 after: n=&n lim=&lim;
%mend; %t6

/* T7: RESET options last across the statements of the step */
title 'T7';
%let q=0;
proc sql;
reset noprint;
select count(*) into :q trimmed from b;
select nm from b where v > &q;
reset print;
select nm from b where v > &q * 5;
%put T7 q=&q;
quit;

/* T8: reference inside a quoted string, %LET chained on the value */
%let w=none;
title 'T8';
proc sql;
select nm into :w trimmed from b where v=20;
%let w2=%upcase(&w);
select nm, "&w" as tag, "&w2" as tag2 from b where nm="&w";
quit;

/* T9: no macro trigger after the INTO: one step, as before */
title 'T9';
proc sql;
select count(*) as cnt into :z9 trimmed from a;
select x from a;
quit;
%put T9 z9=&z9;

/* T10: open code, NOPRINT */
%let n=99;
proc sql noprint; select count(*) into :n trimmed from a; %put T10 inside: &n; quit;
%put T10 after: &n;

/* T11: the step is not closed by QUIT; the next step ends it */
%let k=0;
proc sql noprint;
select max(x) into :k trimmed from a;
%put T11 inside: &k;
data t11; y=&k+1; run;
title 'T11';
proc print data=t11 noobs; run;

/* T12: MPRINT shows each statement once */
%macro t12; %local n;
proc sql noprint;
select count(*) into :n trimmed from b;
create table t12 as select * from b where v > &n;
quit;
%put T12 n=&n sqlobs=&sqlobs;
%mend;
options mprint;
%t12
options nomprint;

/* T13: no QUIT and the reference is in the step that ends PROC SQL */
%let k2=0;
proc sql noprint;
select max(v) into :k2 trimmed from b;
data t13; y=&k2+1; run;
title 'T13';
proc print data=t13 noobs; run;
%put T13 after: &k2;
