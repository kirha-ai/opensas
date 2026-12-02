/* GAP-charlenunknown: lengths of computed PROC SQL character columns. Every
   DS / V / S line below is what SAS 9.4 M9 writes for this program (V: number,
   name, type, length, format, informat, label; S: &SYSINFO of PROC COMPARE
   against a DATA step copy and against itself). A literal is its own length
   (an empty one 1); `a||b` the sum; SUBSTR UPCASE LOWCASE STRIP TRIM LEFT
   RIGHT COMPRESS TRANSLATE PROPCASE REVERSE COMPBL SCAN take their first
   argument's length; CAT CATS CATT CATX TRANWRD IFC QUOTE are 200; COALESCE is
   its longest argument; PUT / INPUT with an explicit width are that width;
   CASE is its longest result; MIN / MAX keep the argument's length. */
options nodate nonumber nocenter ls=200;
%macro chk(ds);
proc contents data=&ds out=_c noprint; run;
proc sort data=_c; by varnum; run;
data _null_; set _c; length line $200;
  if _n_=1 then do; line=cats("DS &ds label=[", memlabel, "] type=[", typemem, "]"); put line; end;
  line=catx(' ', "V &ds", varnum, name, type, length, cats('f=',format,formatl,'.',formatd), cats('i=',informat,informl,'.',informd), cats('l=[',label,']'));
  put line;
run;
data _cp; set &ds; run;
proc compare base=&ds compare=_cp noprint; run;
%let _s1=&sysinfo;
proc compare base=&ds compare=&ds noprint; run;
%let _s2=&sysinfo;
data _null_; put "S &ds copy=&_s1 self=&_s2"; run;
%mend;
data a(label='Input data');
  length grp $6 sub $3;
  format x 8.2 d date9.; informat d date9.; label x='The X' grp='Group';
  input grp $ sub $ x y d :date9.;
  datalines;
alpha a 1.5 10 01JAN2020
alpha b 2.5 20 02JAN2020
beta a 3.5 30 03JAN2020
beta b 4.5 40 04JAN2020
gamma a 5.5 50 05JAN2020
gamma b 6.5 55 06JAN2020
;
proc sort data=a out=as; by grp; run;
proc sql; create table q7 as select grp, count(*) as cnt, mean(x) as mx, max(grp) as mg, max(sub) as ms, sum(y) as sy format=best8., min(d) as md format=date9. from a group by grp; quit;
%chk(q7)
proc sql; create table q2 as select a.grp, b.x from a as a, a as b where a.grp=b.grp and a.sub=b.sub; quit;
%chk(q2)
proc sql; create table q3 as select distinct grp from a union select sub from a; quit;
%chk(q3)
proc sql; create table q5 as select grp length=10, x from a; quit;
%chk(q5)
proc sql; create table q8 as select grp, x, y from a where x>2 order by x desc; quit;
%chk(q8)
proc sql; create table q9 as select a.*, b.mx from a left join (select grp, mean(x) as mx from a group by grp) as b on a.grp=b.grp; quit;
%chk(q9)
proc sql; create table e12 as select grp, max(grp) as a1, min(sub) as a2, count(grp) as a3 from a group by grp; quit;
%chk(e12)
proc sql; create table e13 as select trim(grp) as b1, strip(grp) as b2, catx('-',grp,sub) as b3, substr(grp,2,3) as b4, scan(grp,1) as b5, put(d,date9.) as b7, put(grp,$10.) as b8, ifc(x>3,'yes','no') as b9, lowcase(grp) as b10, propcase(grp) as b11, compress(grp) as b12, translate(grp,'x','a') as b13, tranwrd(grp,'a','bb') as b14, left(grp) as b15, right(grp) as b16, reverse(grp) as b17, coalesce(sub,'longer lit') as b19, trim(grp)||'x' as b20, quote(grp) as b21, '' as b22, ' ' as b23, cat(grp,sub) as b24, put(x,z5.) as b25, strip(put(x,8.2)) as b26, grp||'-'||sub as b27, upcase(substr(grp,1,1)) as b28, compbl(grp) as b29, catt(grp,sub) as b30 from a; quit;
%chk(e13)
proc sql; create table e14 as select case when x>3 then grp else sub end as c1, case when x>3 then 'a' end as c2, case sub when 'a' then 'first' when 'b' then 'second' else grp end as c3, case when x>3 then put(x,5.1) else 'none' end as c4, case when x>3 then upcase(grp) else '' end as c5 from a; quit;
%chk(e14)
proc sql; create table e15 as select grp from a union all select 'longer than six' as grp from a(obs=1); quit;
%chk(e15)
proc sql; create table e16 as select a.grp, b.sub as s2, coalesce(a.grp,b.sub) as c1, a.grp||b.sub as c2 from a as a left join a as b on a.grp=b.grp and a.sub=b.sub; quit;
%chk(e16)
proc sql; create table e17 as select grp, upcase(grp) as ug, calculated ug||'x' as ux, input(sub,$2.) as i1, input('12',2.) as i2, x, sum(x) as sx, d format=mmddyy10., y label='Why' from a group by grp; quit;
%chk(e17)
proc sql; create table e18 as select distinct substr(grp,1,1) as s1, count(*) as n from a group by calculated s1 having count(*)>1 order by s1; quit;
%chk(e18)
proc sql; create table e19 as select * from (select grp, upcase(sub) as us, x*2 as x2 from a) where x2>4; quit;
%chk(e19)
proc sql; create table e20 as select grp, 'x' as lit length=5, sub as s3 length=10 label='S three' from a; quit;
%chk(e20)
