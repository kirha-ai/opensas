/* GAP-viewsandouts: PROC SQL CREATE VIEW. A view stores its query and runs it
   at every read, so it shows the CURRENT rows and columns of its tables (the
   point of a view): PROC PRINT, SET, PROC SORT OUT=, another query and a view
   over the view all read it. Member type VIEW in DICTIONARY.TABLES and
   CONTENTS OUT= (NOBS missing, ENGINE SQLVIEW), EXIST(v) 0 and EXIST(v,'VIEW')
   1, DROP VIEW, and the WARNING pairs for DROP TABLE of a view / DROP VIEW of
   a table. Rows, NOTEs and WARNINGs are those of SAS 9.4 (SAS Studio) for the
   same steps. Invented data. */
data t; input g $ x; datalines;
a 1
a 2
b 3
b 4
;
run;
proc sql;
 create view v as select g, x*2 as y label='twice' format=5.1, x from t where x>1;
 select * from v;
 create view vv as select g, sum(y) as s from v group by g;
 select * from vv;
quit;
%put P1 &syslast;
proc print data=v; run;
data d; set v; z=y+1; run;
proc print data=d; run;
proc contents data=v out=c noprint; run;
proc print data=c noobs; var memname name type length varnum nobs engine memtype; run;
proc sql;
 select memname, memtype, nobs, nvar from dictionary.tables where libname='WORK' and memname in ('T','V','VV');
quit;
/* the table changes: both views show it */
data t; set t end=e; output; if e then do; g='z'; x=9; output; end; run;
proc print data=v; run;
proc print data=vv; run;
%put P2 %sysfunc(exist(v)) %sysfunc(exist(v,view)) %sysfunc(exist(t,view)) %sysfunc(exist(v,data));
proc sort data=v out=s; by descending x; run;
proc print data=s; run;
proc sql;
 create view o as select * from t order by x desc;
 drop view vv;
 create view v as select g from t;
 select * from v;
 create table tt as select * from v;
 create view w as select a.g, b.x from v as a, t as b where a.g=b.g and b.x>2;
 select * from w;
 create view u as select g, count(*) as n, max(x) as mx from t group by g having count(*)>1 order by g;
 select * from u;
 create view un as select g from t union select 'q' as g from t;
 select * from un;
 drop table v;
 drop view t;
 drop view v, w, nosuch;
quit;
proc print data=o; run;
/* `select *` is expanded at each read: a new column of the table appears */
data t; set t; extra=1; run;
proc print data=o; run;
%put P3 %sysfunc(exist(v,view)) %sysfunc(exist(o,view));
