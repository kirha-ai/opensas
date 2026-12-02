/* GAP-comparemore: the PROC COMPARE OUT= data set as SAS 9.4 writes it. Every
   V / R / S line below is what SAS 9.4 M9 writes for this program. Variables
   are _TYPE_ ($8, "Type of Observation"), _OBS_ ("Observation Number"), the
   ID variables, then the compared variables with the base attributes (a
   character one as long as the longer side). No OUTxxx option gives the DIF
   rows; OUTALL gives BASE, COMPARE, DIF and PERCENT. _OBS_ is the base
   observation number on a BASE row, the comparison one on a COMPARE row and
   the number of the matched pair on DIF and PERCENT rows. DIF is comparison
   minus base, PERCENT 100*DIF/base; a missing value on either side gives a
   missing difference; a character difference marks each position . or X.
   OUTNOEQUAL drops the pairs judged all equal and writes .E for the values
   judged equal. METHOD=RELATIVE(d) adds d to the denominator. */
options nodate nonumber nocenter ls=200;
%macro desc(ds);
proc contents data=&ds out=_c noprint; run;
proc sort data=_c; by varnum; run;
data _null_; set _c; length line $200;
  line=catx(' ', "V &ds", varnum, name, type, length, cats('f=',format,formatl,'.',formatd), cats('l=[',label,']'));
  put line;
run;
%mend;
%macro rows(ds);
data _null_; set &ds; put "R &ds " _type_ _obs_ id= x= y= c= d=; run;
%mend;
data b; length c $6; format x 8.2; label y='Why';
 input id x y c $ d :date9.; format d date9.;
 datalines;
1 1.5 10 abc 01JAN2020
2 2.5 20 def 02JAN2020
3 3.5 30 ghi 03JAN2020
4 4.5 40 jkl 04JAN2020
;
data c; length c $6; format x 8.2; label y='Why';
 input id x y c $ d :date9.; format d date9.;
 datalines;
1 1.5 10 abc 01JAN2020
2 2.6 20 dXf 02JAN2020
3 3.5 33 ghi 05JAN2020
5 4.5 40 jkl 04JAN2020
6 1 1 z 04JAN2020
;
proc compare base=b compare=c out=o1 noprint; run;
%let s=&sysinfo;
data _null_; put "S o1 &s"; run;
%desc(o1) %rows(o1)
proc compare base=b compare=c out=o3 outnoequal noprint; run;
%rows(o3)
proc compare base=b compare=c out=o4 outnoequal outbase outcomp noprint; id id; run;
%let s=&sysinfo;
data _null_; put "S o4 &s"; run;
%desc(o4) %rows(o4)
proc compare base=b compare=c out=o5 noprint; id id; var x c; run;
%desc(o5)
data _null_; set o5; put "R o5 " _type_ _obs_ id= x= c=; run;
proc compare base=b compare=c out=o6 outall noprint; id id; run;
%rows(o6)
proc compare base=b compare=b out=o8 noprint; run;
%rows(o8)
proc compare base=b compare=b out=o9 outnoequal noprint; run;
%desc(o9) %rows(o9)
data c2; set c; rename y=yy; z=1; run;
proc compare base=b compare=c2 out=o10 noprint; var y; with yy; run;
%desc(o10)
data _null_; set o10; put "R o10 " _type_ _obs_ y=; run;
proc compare base=b compare=c2 out=o11 outbase outcomp noprint; run;
%desc(o11)
data _null_; set o11; put "R o11 " _type_ _obs_ id= x= c= d=; run;
proc compare base=b compare=c out=o12 noprint criterion=0.05; run;
%rows(o12)
proc compare base=b compare=c out=o13 noprint method=absolute criterion=0.5 outnoequal; run;
%rows(o13)
data c3; set c; if _n_ in (2,3); run;
data bm; set b; if _n_=2 then x=.; if _n_=3 then c=''; if _n_=4 then do; y=0; d=.a; end; if _n_=1 then y=.; run;
data cm; set c; if _n_=1 then y=.; if _n_=3 then x=.; if _n_=4 then d=.b; run;
proc compare base=bm compare=cm out=p1 outall noprint; run;
%let s=&sysinfo;
data _null_; put "S p1 &s"; run;
%rows(p1)
proc compare base=bm compare=cm out=p2 outdif outpercent outnoequal noprint; run;
%rows(p2)
proc compare base=b compare=c3 out=p3 outall noprint; id id; run;
%let s=&sysinfo;
data _null_; put "S p3 &s"; run;
%rows(p3)
proc compare base=b compare=c3 out=p4 outdif noprint; id id; run;
%rows(p4)
proc compare base=b compare=c out=p5 outbase outdif outnoequal noprint; id id; var y; run;
data _null_; set p5; put "R p5 " _type_ _obs_ id= y=; run;
data bl; length s $3 t $8; s='abc'; t='abcdefgh'; n=1; output; s='x'; t='y'; n=2; output; run;
data cl; length s $5 t $4; s='abcde'; t='abcd'; n=1; output; s='x'; t='z'; n=3; output; run;
proc compare base=bl compare=cl out=p6 outall noprint; run;
%let s=&sysinfo;
data _null_; put "S p6 &s"; run;
%desc(p6)
data _null_; set p6; put "R p6 " _type_ _obs_ s= t= n=; run;
proc compare base=b compare=c out=p7(label='lab' drop=d) outcomp noprint; run;
%desc(p7)
proc compare base=b compare=c out=p8 outbase noprint method=percent criterion=5; run;
%let s=&sysinfo;
data _null_; put "S p8 &s"; run;
%rows(p8)
proc compare base=b compare=c out=p9 outdif noprint method=relative(0.5) criterion=0.02 outnoequal; run;
%let s=&sysinfo;
data _null_; put "S p9 &s"; run;
%rows(p9)
proc compare base=b compare=c out=p10 outdif noprint method=relative criterion=0.039 outnoequal; run;
%rows(p10)
proc compare base=b compare=c out=p11 outdif noprint method=relative(0.5) criterion=0.039 outnoequal; run;
%rows(p11)
