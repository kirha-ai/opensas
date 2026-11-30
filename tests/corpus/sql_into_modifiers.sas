/* ISS-sqlintomod (GH#64): PROC SQL `SELECT ... INTO` per-target modifiers and
   the blank padding of an unmodified target.

   Before: TRIMMED, NOTRIM, a per-target SEPARATED BY, several SEPARATED BY
   targets and the open range `:v1-` all failed with "unsupported SELECT"; and,
   silently, a plain single target was blank-trimmed where SAS keeps the padding,
   every numeric was written in full (123456789) where SAS writes it through
   BEST8. (1.2346E8), and &SQLOBS reported every row where SAS reports the rows
   it fetched.

   SAS 9.4 rules, every line of the expected output taken from a real SAS 9.4 run
   of this file (2026-11-30):
     :v [TRIMMED]                      first row; PADDED (BEST8. / the column
                                       format / the character length) unless TRIMMED
     :v1-:vn | :v1- [NOTRIM]           one row per variable, trimmed unless NOTRIM;
                                       only as many variables as there are rows
     :v SEPARATED BY 'x' [NOTRIM]      all rows joined, trimmed unless NOTRIM
   and each target of a comma list keeps its own shape. Zero rows bind nothing.

   The padded value is then used the ordinary way: %LET, a macro-call argument
   and a macro-function argument drop its unquoted leading/trailing blanks after
   resolution (`%let n=&n;` is the standard trim idiom) - also fixed here, in
   macro.zig, because padding without it would break that idiom.

   Values are shown from DATA steps after each QUIT (a %PUT goes to the log, and
   opensas resolves macro statements placed inside a PROC SQL step before the
   step runs). The misuse errors (`:v1-:v2 trimmed`, `separated by ',' trimmed`,
   `:v notrim`) are pinned in sql_into_modifier_error.sas and in the
   "GH#64 ISS-sqlintomod" test blocks of src/sql.zig. */

data sample;
  length grp $6 c $5;
  id=1; grp='A'; big=123456789.25; d='01JAN2020'd; m=.;   sm=.a; c=' lead'; output;
  id=2; grp='B'; big=0.5;          d='15FEB2021'd; m=3.5; sm=._; c='';      output;
  format d date9.;
run;
data empty; set sample; stop; run;

/* ---- single target: PADDED unless TRIMMED ---- */
proc sql noprint;
  select count(*) into :plain from sample;
quit;
data _null_; put "R plain=[&plain] sqlobs=&sqlobs"; run;
proc sql noprint;
  select count(*), max(id) into :c2, :m2 from sample;
  select grp into :p1 from sample;
  select count(*) into :s trimmed from sample;
  select grp into :st trimmed from sample;
  select grp, id into :g2 trimmed, :i2 from sample;
  select grp, id into :g3, :i3 trimmed from sample;
  select c into :c1 from sample;
  select c into :c1t trimmed from sample;
  select * into :star1 from sample(keep=id);
quit;
data _null_; put "R c2=[&c2] m2=[&m2] p1=[&p1] s=[&s] st=[&st]"; run;
data _null_; put "R g2=[&g2] i2=[&i2] g3=[&g3] i3=[&i3]"; run;
data _null_; put "R c1=[&c1] c1t=[&c1t] star1=[&star1]"; run;

/* ---- numeric text is the column format, BEST8. when there is none ---- */
proc sql noprint;
  select big into :big1 from sample;
  select big into :big1t trimmed from sample;
  select big format=12.2 into :bf from sample;
  select d into :d1 from sample;
  select d format=yymmdd10. into :d2 from sample;
  select id format=z5. into :z from sample;
  select m into :m1 from sample;
  select m into :m1t trimmed from sample;
  select sm into :sm1 from sample;
  select id*1000000 into :mil from sample;
  select 12345678 into :e8 from sample;
  select 123456789 into :e9 from sample;
  select -1.5 into :neg from sample;
  select 1/3 into :third from sample;
quit;
data _null_; put "R big1=[&big1] big1t=[&big1t] bf=[&bf] d1=[&d1] d2=[&d2] z=[&z]"; run;
data _null_; put "R m1=[&m1] m1t=[&m1t] sm1=[&sm1] mil=[&mil] e8=[&e8] e9=[&e9] neg=[&neg] third=[&third]"; run;

/* ---- ranges: trimmed unless NOTRIM; only as many variables as rows ---- */
%let r3=untouched;
proc sql noprint;
  select id into :v1-:v2 from sample;
  select id into :d1- from sample;
  select id into :r1-:r5 from sample;
  select id into :b1-:b2 notrim from sample;
  select id into :e1- notrim from sample;
  select id into :th1 through :th2 from sample;
  select id into :tr1 thru :tr2 from sample;
  select c into :cr1-:cr2 from sample;
  select c into :cq1-:cq2 notrim from sample;
  select big into :bg1-:bg2 from sample;
  select id format=z5. into :zr1- from sample;
  select id into :w01- from sample;
quit;
data _null_; put "R v1=[&v1] v2=[&v2] d1=[&d1] d2=[&d2] r1=[&r1] r2=[&r2] r3=[&r3]"; run;
data _null_; put "R b1=[&b1] b2=[&b2] e1=[&e1] e2=[&e2] th2=[&th2] tr2=[&tr2]"; run;
data _null_; put "R cr1=[&cr1] cr2=[&cr2] cq1=[&cq1] cq2=[&cq2] bg1=[&bg1] bg2=[&bg2] zr2=[&zr2] w02=[&w02]"; run;
proc sql noprint;
  select id into :k1-:k1 from sample;
quit;
data _null_; put "R k1=[&k1] sqlobs=&sqlobs"; run;
proc sql noprint;
  select id into :h1-:h5 from sample;
quit;
data _null_; put "R sqlobs=&sqlobs"; run;

/* ---- SEPARATED BY: trimmed unless NOTRIM ---- */
proc sql noprint;
  select id into :ids separated by ',' from sample;
  select id into :idn separated by ',' notrim from sample;
  select grp into :gn separated by ',' notrim from sample;
  select c into :cs separated by ',' from sample;
  select c into :cn separated by ',' notrim from sample;
  select big into :bgs separated by '|' from sample;
  select big format=12.2 into :bfs separated by '|' from sample;
  select m into :ms separated by ',' from sample;
  select sm into :sms separated by ',' from sample;
  select id into :sep2 separated by ', ' from sample;
  select id into :mab separated by 'ab' NOTRIM from sample;
  select distinct grp into :dg separated by ' ' from sample;
quit;
data _null_; put "R ids=[&ids] idn=[&idn] gn=[&gn] cs=[&cs] cn=[&cn]"; run;
data _null_; put "R bgs=[&bgs] bfs=[&bfs] ms=[&ms] sms=[&sms] sep2=[&sep2] mab=[&mab] dg=[&dg] sqlobs=&sqlobs"; run;

/* ---- mixed lists: every target keeps its own shape ---- */
proc sql noprint;
  select id, grp into :j separated by ',', :k separated by '/' from sample;
  select id, grp into :l separated by ',', :m from sample;
  select id, grp into :n1 trimmed, :o1 separated by '+' from sample;
  select id, grp into :t1-:t2, :u1-:u2 from sample;
  select id, grp into :xa1-:xa2 notrim, :ya1-:ya2 from sample;
  select id, grp into :me1-:me2, :mf from sample;
  select id, grp into :mg, :mh1- from sample;
  select id, grp into :mi separated by ',' notrim, :mj separated by '/' from sample;
quit;
data _null_; put "R j=[&j] k=[&k] l=[&l] m=[&m] n1=[&n1] o1=[&o1]"; run;
data _null_; put "R t1=[&t1] t2=[&t2] u1=[&u1] u2=[&u2] xa1=[&xa1] ya1=[&ya1]"; run;
data _null_; put "R me1=[&me1] me2=[&me2] mf=[&mf] mg=[&mg] mh1=[&mh1] mh2=[&mh2] mi=[&mi] mj=[&mj] sqlobs=&sqlobs"; run;

/* ---- zero rows bind nothing; an aggregate over zero rows is one row ---- */
%let pre=before;
proc sql noprint;
  select id into :pre from empty;
quit;
data _null_; put "R pre=[&pre] sqlobs=&sqlobs"; run;
proc sql noprint;
  select id into :z1-:z3 from empty;
  select id into :zs separated by ',' from empty;
  select count(*) into :zc from empty;
quit;
data _null_; put "R z1=%symexist(z1) zs=%symexist(zs) zc=[&zc]"; run;

/* ---- single target reads ONE row under NOPRINT, every row without it ---- */
proc sql noprint;
  select id into :one from sample;
quit;
data _null_; put "R one=[&one] sqlobs=&sqlobs"; run;

/* ---- the padded value in ordinary use: %LET, a macro call and a macro
   function all drop its unquoted leading blanks; quoting keeps them ---- */
data _null_; call symput('sp', '   7  '); run;
%macro show(a, b=);
  data _null_; put "R a=[&a] b=[&b]"; run;
%mend;
%show(&plain, b= &sp );
%show(%str( x ), b=%str( y ));
%let n=&plain;
%let l3=&plain&sp;
%let l4=%str( )&sp;
%let l5=&sp%str( );
%let l6=%quote(&sp);
%let len=%length(&plain);
%let up=%upcase(&sp);
%let sub=%substr(&plain,1,1);
%let idx=%index(&plain,2);
%let lq=%length(%quote(&sp));
data _null_;
  x = &plain + 1;
  length q $12;
  q = "[&plain]";
  put "R " x= q= "n=[&n] l3=[&l3] l4=[&l4] l5=[&l5] l6=[&l6]";
  put "R len=&len up=[&up] sub=[&sub] idx=&idx lq=&lq";
run;
