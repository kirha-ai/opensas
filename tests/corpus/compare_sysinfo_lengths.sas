/* GH#68: bit 16 needs every character length. These producers now record the
   length SAS 9.4 assigns: INPUT with an inline informat or columns, a variable
   created by SUBSTR/UPCASE/SCAN/... (first argument's length), `a||b` (sum),
   CATS/CATX/TRANWRD/IFC/... (200), PUT with an explicit width, and PROC
   TRANSPOSE (_NAME_ $8). REF declares the lengths SAS 9.4 reports for A, so "same" is 0
   only when every recorded length matches SAS; "differs" changes one of them.
   Values are those SAS 9.4 reports for this program. */
%macro rec(k);
  %global s_&k;
  %let s_&k=&sysinfo;
%mend;
data a;
  length s $7;
  input id name $12. c $ 20-25 @30 d $char4. e :$15.;
  s='abc'; n=12.5;
  u1=substr(name,2,3); u2=put(n,8.2); u4=upcase(s); u5=strip(s);
  u6=trim(s)||name; u7=cats(s,name); u8=scan(name,1); u9=put(s,$5.);
  u12=put(id,z3.); u13=lowcase(name); u14=s||'xy'; u15=catx('-',s,name);
  u16=put(n,date9.); u18=tranwrd(s,'a','b'); u27=ifc(n>1,'yes','no');
  u33=byte(65); u37=substr(s,2);
  datalines;
1 abcdef           xyzabc   dddd eee
;
run;
data ref;
  length s $7 name $12 c $6 d $4 e $15
         u1 $12 u2 $8 u4 $7 u5 $7 u6 $19 u7 $200 u8 $12 u9 $5 u12 $3 u13 $12
         u14 $9 u15 $200 u16 $9 u18 $200 u27 $200 u33 $1 u37 $7;
  set a;
run;
proc compare base=a compare=ref noprint; run; %rec(same)
data ref2; length u6 $20; set ref; run;
proc compare base=a compare=ref2 noprint; run; %rec(differs)
data b; set a; v1=substr(name,1,2); v2=put(n,5.1); run;
data refb; length v1 $12 v2 $5; set b; run;
proc compare base=b compare=refb noprint; run; %rec(after_set)

proc transpose data=a out=t; var n id; run;
data tref; length _name_ $8; set t; run;
proc compare base=t compare=tref noprint; run; %rec(transpose)
data _null_;
  put "same &s_same";
  put "differs &s_differs";
  put "after_set &s_after_set";
  put "transpose &s_transpose";
run;
