/* CONTENTS OUT= with SAS's full set of 41 variables. Every K / C / D / T / N
   line below is what SAS 9.4 M9 writes for this program. K: the descriptor
   of the OUT= data set (number, name, type, length, format, label). C / D:
   the values. JUST is 1 for a numeric variable; NPOS places the 8-byte
   numerics first, then the 4-byte ones, the other numerics and the character
   variables; SORTED / SORTEDBY / CHARSET / NODUPKEY / NODUPREC describe the
   last PROC SORT (a descending key is negative) and are blank on a DATA step
   copy or after PROC APPEND. Rows come in name order, a trailing number
   compared as a number, whatever VARNUM says. A PROC DATASETS ATTRIB
   FORMAT=6.1 / INFORMAT=8.2 is stored as F6.1 / F8.2 (line A). CRDATE and
   MODATE are only checked to be set (line T). */
options nodate nonumber nocenter ls=250;
data a(label='Lab' type=corr); length c1 $3 n3 3 n8a 8 c2 $10 n5 5 n4 4 c3 $1 n8b 8 n7 7 n3b 3;
 format n8a 8.2 c2 $char10.; informat n4 5.; label c1='See one';
 retain c1 'a' c2 'b' c3 'c' n3 n8a n5 n4 n8b n7 n3b 1; output; n8a=0; output; run;
%macro co(ds);
proc contents data=&ds out=_c noprint; run;
proc sort data=_c; by varnum; run;
data _null_; set _c;
 put "C &ds " name= type= length= varnum= just= npos= nobs= engine= delobs= idxusage= memtype= idxcount= protect= flags= compress= reuse=;
 put "D &ds " name= sorted= sortedby= charset= collate= nodupkey= noduprec= encrypt= pointobs= genmax= gennum= gennext= transcod= memlabel= typemem= libname= memname=;
 if _n_=1 then do; z=(crdate>0); z2=(modate>=crdate); put "T &ds " z= z2=; end;
run;
%mend;
%co(a)
proc sort data=a out=s1; by c1 descending n8a; run;
%co(s1)
proc sort data=a out=s2 nodupkey; by c2; run;
%co(s2)
proc sort data=a out=s3 noduprecs; by n4 c1; run;
%co(s3)
data e; length x 8 y $5; stop; run;
%co(e)
proc sort data=a; by c1; run;
%co(a)
data b; set a; run;
%co(b)
proc sort data=a out=s4(label='x'); by descending c2 n4; run;
proc append base=s4 data=a; run;
%co(s4)
proc contents data=a out=_c noprint; run;
proc contents data=_c out=_d noprint; run;
proc sort data=_d; by varnum; run;
data _null_; set _d; put "K " varnum name type length format= formatl= label; run;
data o; B=1; a=1; C=1; _x=1; x10=1; x2=1; x1=1; Zz=1; zA=1; run;
proc contents data=o out=k noprint; run;
data _null_; set k; put "N " name varnum; run;
proc contents data=o out=k2 noprint varnum; run;
data _null_; set k2; put "N2 " name varnum; run;
data m; a=1; b=2; run;
proc datasets lib=work nolist; modify m; attrib a informat=8.2 format=6.1; quit;
proc contents data=m out=c1 noprint; run;
data _null_; set c1; put "A " name format= formatl= formatd= informat= informl= informd=; run;
