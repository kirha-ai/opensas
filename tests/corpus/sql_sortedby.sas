/* GAP-sysinfometa: the sort record PROC SQL leaves on a table it creates, as
   CONTENTS OUT= reports it. Checks the expected output values. */
data a;
  input g $ x y;
  datalines;
b 2 1
a 1 2
b 1 3
a 2 4
b 1 3
;
%macro c(d);
proc contents data=&d out=o noprint; run;
data _null_;
  set o;
  put "&d " name= sorted= sortedby= nodupkey=;
run;
%mend;
proc sql;
  create table ord as select * from a order by g, x;
  create table ordesc as select * from a order by g desc, x;
  create table notsel as select g, x from a order by y;
  create table prefix as select g, x from a order by g, y;
  create table expr as select g, x from a order by upcase(g), x;
  create table pos as select g, x from a order by 2 desc, 1;
  create table alias as select g, x as q from a order by x;
  create table calc as select g, x+1 as z from a order by calculated z;
  create table const as select g, 1 as k, x from a order by g, k, x;
  create table plain as select * from a;
  create table grp as select g, x, count(*) as n from a group by x, g;
  create table grpone as select g, count(*) as n from a group by g, x;
  create table grpagg as select g, x, count(*) as n from a group by g, x order by n, x;
  create table grpsame as select g, sum(x) as s from a group by g order by g;
  create table total as select count(*) as n from a;
  create table both as select g, x from a union all select g, y from a order by x, g;
  create table ren(rename=(g=h)) as select * from a order by g;
  create table cut(drop=x) as select * from a order by g, x, y;
  create table none(keep=x) as select * from a order by g, x;
quit;
%c(ord)
%c(ordesc)
%c(notsel)
%c(prefix)
%c(expr)
%c(pos)
%c(alias)
%c(calc)
%c(const)
%c(plain)
%c(grp)
%c(grpone)
%c(grpagg)
%c(grpsame)
%c(total)
%c(both)
%c(ren)
%c(cut)
%c(none)
/* a sorted input hands its keys on */
proc sort data=a out=s;
  by g x;
run;
proc sql;
  create table inh as select g as h, x, y from s where y > 0;
  create table inhkey as select x, y from s;
  create table keeps as select * from s order by g;
  create table other as select * from s order by y;
  create table added as select * from s;
  insert into added values('z', 9, 9);
  create table nothing as select * from s;
  insert into nothing select * from a where x > 99;
  create table fewer as select * from s;
  delete from fewer where g = 'a';
quit;
%c(inh)
%c(inhkey)
%c(keeps)
%c(other)
%c(added)
%c(nothing)
%c(fewer)
