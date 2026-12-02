/* GAP-sysinfometa / GAP-charlenunknown: attributes of DATA step and PROC
   DATASETS outputs. Every DS / V / S line below is what SAS 9.4 M9 writes for
   this program (V: number, name, type, length, format, informat, label; S:
   &SYSINFO of PROC COMPARE against a DATA step copy and against itself). The
   LABEL= and TYPE= data set options set the label and type; `format x;`
   leaves NO format on the data set; VVALUE is $200; PROC DATASETS MODIFY
   stores a nameless numeric w.d format or informat as Fw.d. */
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
data d1(label='Out label' type=corr); set a; z=put(x,5.1); w=grp||sub; u=substr(grp,1,2); n=length(grp); run;
%chk(d1)
data d2; set a; array c{2} $4 c1 c2; c1='ab'; t=upcase(grp); v=cats(grp,sub); q=put(y,z5.); r=put(grp,$3.); k=scan(grp,1); e=compress(grp); f=trim(grp)||'x'; g=repeat('a',3); h=left(sub); run;
%chk(d2)
data d2b; set a; t=upcase(grp); run;
proc datasets lib=work nolist; modify d2b(label='Mod label'); label t='T lab'; format y 6.1; run; quit;
%chk(d2b)
data v1; set a(rename=(x=xx)); keep grp xx; run;
%chk(v1)
data v2(label='two'); merge as(in=i1) as(keep=grp x rename=(x=z)); by grp; retain k 'abc'; length n1 4; n1=1; m=n1; run;
%chk(v2)
data v3; set a; attrib nv length=$12 label='New var' format=$char12. informat=$char12.; nv=grp; format x; label y=' '; informat d; run;
%chk(v3)
data v4; length c $5; input c $ n dt :yymmdd10. cc $char3. @22 tm time8.; format dt yymmdd10. tm time5.; datalines;
abc 1 2020-01-01 xyz 12:30:00
;
%chk(v4)
data v5; set a; by grp; if first.grp then cnt=0; cnt+1; if last.grp; tot=sum(x,y); c1=cat(grp,sub); c2=catx('-',grp,sub); c3=strip(grp); c4=put(d,date9.); c5=tranwrd(grp,'a','bb'); c6=ifc(x>3,'yes','no'); c7=substr(grp,2); c8=vvalue(x); c9=propcase(grp); c10=lowcase(sub)||upcase(sub); c11=put(x,best12.); c12=put(grp,$10.); c13=translate(grp,'x','a'); c14=reverse(grp); c15=coalescec(grp,sub); c16=scan(grp,1,'a'); c17=input(sub,$1.); c18=byte(65); c19=quote(grp); c20=catt(grp,sub); run;
%chk(v5)
data e9; set a; format x; informat d; label grp=' '; c8=vvalue(x); c9=vvalue(grp); run;
%chk(e9)
data e11; set a; format y f6.1 x best. sub $5. d; informat y f6.1 sub $char3.; run;
%chk(e11)
