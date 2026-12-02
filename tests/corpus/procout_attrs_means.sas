/* GAP-sysinfometa: attributes of PROC MEANS / SUMMARY OUTPUT data sets. Every
   DS / V / S line below is what SAS 9.4 M9 writes for this program (V: number,
   name, type, length, format, informat, label; S: &SYSINFO of PROC COMPARE
   against a DATA step copy and against itself). BY, CLASS and ID variables keep
   length, label, format and informat. Every statistic column takes the
   analysis variable's label; MEAN STD STDERR MIN MAX RANGE SUM LCLM UCLM,
   MEDIAN, the quantiles, QRANGE and MODE also take its format and informat;
   N NMISS SUMWGT VAR CV CSS USS SKEW KURT T PROBT do not. The _STAT_ form
   keeps label, format and informat of each analysis variable. */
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
proc means data=a noprint; class grp; var x y; output out=m1 mean= sum=/autoname; run;
%chk(m1)
proc means data=a noprint; class grp sub; var x; output out=m2 mean=mx n=nx std=sx; run;
%chk(m2)
proc summary data=a; class grp; var x; output out=m4 min=mn max=mx median=md; run;
%chk(m4)
proc means data=a noprint; by grp; var x d; output out=m5 mean=; run;
%chk(m5)
proc means data=a noprint; class grp; var x; id sub; output out=m7 n=n nmiss=nm sum=s css=c var=v; run;
%chk(m7)
proc means data=a noprint; var x y; output out=m8 mean=; run;
%chk(m8)
proc means data=a noprint; class d; format d monyy7.; var x; output out=m9 mean=; run;
%chk(m9)
proc means data=a noprint; class grp; var x; output out=n1 n=s1 nmiss=s2 mean=s3 std=s4 stderr=s5 min=s6 max=s7 range=s8 sum=s9 sumwgt=s10 var=s11 cv=s12 css=s13 uss=s14 skew=s15 kurt=s16 t=s17 probt=s18 lclm=s19 uclm=s20 median=s21 q1=s22 q3=s23 p1=s24 p5=s25 p10=s26 p90=s27 p95=s28 p99=s29 qrange=s30 mode=s31; run;
%chk(n1)
proc means data=a noprint; var d; output out=n2 n=s1 mean=s3 std=s4 min=s6 var=s11 median=s21 range=s8 sum=s9; run;
%chk(n2)
proc means data=a noprint; class grp sub; var x y; output out=n3 mean(x)=mx sum(y)=sy max=; run;
%chk(n3)
proc summary data=a nway missing; class grp d; var x; output out=n7 sum=; run;
%chk(n7)
proc means data=a noprint; class x; var y; output out=n8 mean=; run;
%chk(n8)
proc means data=a noprint; var x; output out=n9 mean=m1 mean=m2 n=; run;
%chk(n9)
data b; set as; informat x 8.2; label y='Why'; run;
proc means data=b noprint; by grp; var x y d; output out=e1; run;
%chk(e1)
data b; set as; informat x 8.2; label y='Why'; run;
proc summary data=b; var x y; output out=e2(label='own'); run;
%chk(e2)
