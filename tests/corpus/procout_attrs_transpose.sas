/* GAP-sysinfometa: attributes of PROC TRANSPOSE output data sets. Every DS / V
   / S line below is what SAS 9.4 M9 writes for this program (V: number, name,
   type, length, format, informat, label; S: &SYSINFO of PROC COMPARE against a
   DATA step copy and against itself). _NAME_ is labelled "NAME OF FORMER
   VARIABLE"; _LABEL_ is $40 or as long as the longest label, labelled "LABEL
   OF FORMER VARIABLE"; BY and COPY variables keep their attributes and COPY
   variables follow the BY variables; the transposed columns carry the VAR
   variables' format when all share one, and the longest VAR length. The four
   PROC PRINT listings pin the COPY rows (the k-th output row of a BY group
   carries the k-th observation's COPY values; the group is padded to the
   longer of the VAR list and its observations); their values are those of the
   SAS 9.4 listing. */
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
proc transpose data=a out=t1; var x y; run;
%chk(t1)
proc transpose data=as out=t2; by grp; id sub; var x y; run;
%chk(t2)
proc transpose data=as out=t3 name=nm label=lb prefix=p; by grp; var x y; run;
%chk(t3)
proc transpose data=as out=t4; by grp; id sub; idlabel sub; var x; run;
%chk(t4)
data b; set a; length lv $20 nm_long_variable_name 8; lv=grp; nm_long_variable_name=x; label nm_long_variable_name='A label that is quite long, longer than forty characters in total'; format nm_long_variable_name y 6.1; run;
proc transpose data=b out=t5; var nm_long_variable_name y; run;
%chk(t5)
data b; set a; length lv $20; lv=grp; label sub='Sub lab'; format sub $5.; run;
proc transpose data=b out=t6; var grp lv sub; run;
%chk(t6)
data b; set as; format y 8.2; informat x y 5.; label y='The X'; run;
proc transpose data=b out=t7; by grp; var x y; copy d; run;
%chk(t7)
proc transpose data=as out=t8(label='T lab') prefix=v_ suffix=_z; by grp; id sub; var x; run;
%chk(t8)
data b; set a; drop grp sub; run;
proc transpose data=b out=t11; run;
%chk(t11)
proc transpose data=a out=t12(drop=_label_) name=vname; var x d; run;
%chk(t12)
data b; x=1; y=2; run;
proc transpose data=b out=t13; run;
%chk(t13)
data b; set as; label x='x'; run;
proc transpose data=b out=t14; by grp sub; var x y; run;
%chk(t14)
data b; set a; format sub $5.; run;
proc transpose data=b out=e3; var sub; run;
%chk(e3)
data b; set a; format sub grp $char8.; run;
proc transpose data=b out=e4; var sub grp; run;
%chk(e4)
data b; set a; length n4 4 n5 5; n4=x; n5=y; run;
proc transpose data=b out=e5; var n4 n5; run;
%chk(e5)
data b; set a; length n4 n5 4; n4=x; n5=y; run;
proc transpose data=b out=e6; var n4 n5; run;
%chk(e6)
proc transpose data=as out=g1; by grp; var x; copy d sub; run;
%chk(g1)
proc print data=g1; run;
proc transpose data=as out=g2; by grp; var x y d; copy sub; run;
%chk(g2)
proc print data=g2; run;
proc transpose data=a out=g3; var x y; copy grp d; run;
%chk(g3)
proc print data=g3; run;
proc transpose data=as out=g4; by grp; id sub; var x y; copy d; run;
%chk(g4)
proc print data=g4; run;
