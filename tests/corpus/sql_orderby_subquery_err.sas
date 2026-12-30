/* BUG-sqlinlinevieworderby: an ORDER BY may only END a whole PROC SQL query.
   Inside a parenthesized query (an in-line view, an IN / EXISTS / ANY / scalar
   subquery, a parenthesized set-operator arm) or ahead of a set operator it is
   a SYNTAX ERROR in SAS 9.4M9 - "ERROR 79-322: Expecting a )." (ERROR 22-322
   in some placements) - nothing is listed or written, PROC SQL sets NOEXEC so
   the rest of the step does not run, and &SYSERR is 1012. opensas used to run
   every one of these and print rows at rc 0. Each failing step below is
   followed by a statement that must NOT run (no table Zn, no listing); the
   steps between them are the placements SAS accepts, with the rows SAS prints.
   Invented data (D-011). expect-rc: 1 */
options nosyntaxcheck;
data a; do x=1 to 5; output; end; run;
data b; do x=2 to 6; y=x*10; output; end; run;

/* accepted: ORDER BY ends the outer query, in-line view has none */
proc sql; select x from (select x from a) as t order by x desc; quit;
%put A1 syserr=&syserr;

/* E1 the ticket's statement: in-line view, no alias */
proc sql;
  select x from (select x from a order by x desc);
  create table z1 as select * from a;
quit;
%put E1 syserr=&syserr z1=%sysfunc(exist(z1));

/* E2 with an alias; E3 nested two levels; E4 as a join operand */
proc sql; select t.x from (select x from a order by x desc) as t; create table z2 as select * from a; quit;
%put E2 syserr=&syserr z2=%sysfunc(exist(z2));
proc sql; select x from (select x from (select x from a order by x) as u) as t; create table z3 as select * from a; quit;
%put E3 syserr=&syserr z3=%sysfunc(exist(z3));
proc sql;
  select a.x, t.y from a inner join (select x, y from b order by y desc) as t on a.x=t.x;
  create table z4 as select * from a;
quit;
%put E4 syserr=&syserr z4=%sysfunc(exist(z4));

/* E5 CREATE TABLE AS over the view; E6 INSERT ... SELECT; E7 SELECT INTO */
proc sql; create table z5 as select x from (select x from a order by x desc); quit;
%put E5 syserr=&syserr z5=%sysfunc(exist(z5));
proc sql;
  create table c6 (x num);
  insert into c6 select x from (select x from a order by x desc);
  create table z6 as select * from a;
quit;
proc sql noprint; select count(*) into :n6 trimmed from c6; quit;
%put E6 rows_in_c6=&n6 z6=%sysfunc(exist(z6));
%let m7=unset;
proc sql; select x into :m7 separated by ' ' from (select x from a order by x desc); quit;
%put E7 syserr=&syserr m7=&m7;

/* accepted: a subquery without ORDER BY, the outer query sorted */
proc sql; select x from a where x in (select x from b) order by x desc; quit;
%put A2 syserr=&syserr;

/* E8 IN; E9 EXISTS; E10 scalar; E11 ANY; E12 select-list scalar subquery */
proc sql; select x from a where x in (select x from b order by x); create table z8 as select * from a; quit;
%put E8 syserr=&syserr z8=%sysfunc(exist(z8));
proc sql; select x from a where exists (select x from b where b.x=a.x order by x); create table z9 as select * from a; quit;
%put E9 syserr=&syserr z9=%sysfunc(exist(z9));
proc sql; select x from a where x = (select max(x) from b order by 1); create table z10 as select * from a; quit;
%put E10 syserr=&syserr z10=%sysfunc(exist(z10));
proc sql; select x from a where x > any (select x from b order by x); create table z11 as select * from a; quit;
%put E11 syserr=&syserr z11=%sysfunc(exist(z11));
proc sql; select x, (select max(y) from b order by 1) as m from a; create table z12 as select * from a; quit;
%put E12 syserr=&syserr z12=%sysfunc(exist(z12));

/* accepted: ORDER BY after the LAST arm sorts the whole set result */
proc sql;
  select x from a union select x from b order by x desc;
  select x from a except select x from b order by x desc;
  select x from a intersect select x from b order by x desc;
quit;
%put A3 syserr=&syserr;

/* E13 ORDER BY ahead of UNION; E14 ahead of EXCEPT; E15 in a parenthesized
   arm; E16 at the end of a set query that is itself an in-line view */
proc sql; select x from a order by x desc union select x from b; create table z13 as select * from a; quit;
%put E13 syserr=&syserr z13=%sysfunc(exist(z13));
proc sql; select x from a order by x except select x from b; create table z14 as select * from a; quit;
%put E14 syserr=&syserr z14=%sysfunc(exist(z14));
proc sql; select x from a union (select x from b order by x); create table z15 as select * from a; quit;
%put E15 syserr=&syserr z15=%sysfunc(exist(z15));
proc sql; select x from (select x from a union select x from b order by x); create table z16 as select * from a; quit;
%put E16 syserr=&syserr z16=%sysfunc(exist(z16));

/* accepted: the parentheses of an IN list are not a query; CREATE TABLE AS
   keeps its own trailing ORDER BY; the next step runs normally */
proc sql;
  select x from (select x from a where x in (1,2,3)) order by x desc;
  create table c17 as select x from a union select x from b order by x desc;
  select * from c17;
quit;
%put A4 syserr=&syserr;
