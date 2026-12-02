/* GAP-sysinfometa: attributes of PROC RANK, APPEND, SORT, CONTENTS OUT= and
   PROC SQL CREATE TABLE outputs. Every DS / V / S line below is what SAS 9.4
   M9 writes for this program (V: number, name, type, length, format, informat,
   label; S: &SYSINFO of PROC COMPARE against a DATA step copy and against
   itself). RANK keeps the copied variables' attributes, labels a RANKS
   variable "Rank for Variable x" and, without RANKS, strips the format and
   informat of the ranked variable and labels it "Values of x Were Replaced by
   Ranks". APPEND to a new BASE= copies the data set label and type. A
   CREATE TABLE t(label=...) AS takes data set options. */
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
proc sort data=a out=s1; by descending x; run;
%chk(s1)
proc rank data=a out=r1; var x y; run;
%chk(r1)
proc rank data=a out=r2 groups=3; var x; ranks rx; run;
%chk(r2)
proc append base=ap1 data=a; run;
%chk(ap1)
data d1(label='Out label' type=corr); set a; run;
proc sort data=d1 out=s2 nodupkey; by grp; run;
%chk(s2)
proc corr data=a noprint outp=c1; var x y; run;
proc sort data=c1 out=s3; by _name_; run;
%chk(s3)
proc corr data=a noprint outp=c1; var x y; run;
data d3; set c1; run;
%chk(d3)
proc summary data=a; class grp; var x; output out=m4 min=mn max=mx median=md; run;
data d4; merge a(keep=grp sub x) m4(keep=grp mx); by grp; run;
%chk(d4)
data b; set a; informat x 8.2 y comma9.; label y='Why'; format y comma9.1; run;
proc rank data=b out=r3; var x y; run;
%chk(r3)
data b; set a; informat x 8.2 y comma9.; label y='Why'; format y comma9.1; run;
proc rank data=b out=r4 descending ties=low; var X y; ranks RX ry; run;
%chk(r4)
data base(label='Base lab'); set a; if _n_<3; run;
data add(label='Add lab'); set a; format x 5.1; label x='Other'; run;
proc append base=base data=add; run;
%chk(base)
proc sort data=a out=s4(label='Sorted'); by x; run;
%chk(s4)
data b(type=corr label='typed'); set a; run;
proc append base=e8 data=b; run;
%chk(e8)
proc contents data=a out=g5(keep=libname memname memlabel typemem name type length varnum label format formatl formatd informat informl informd) noprint; run;
%chk(g5)
proc sql; create table g6(label='SQL lab') as select * from a; create table g7(drop=x label="t" type=corr) as select grp,x,y from a; quit;
%chk(g6)
%chk(g7)
