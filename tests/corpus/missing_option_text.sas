/* OPTIONS MISSING= applies wherever an ordinary missing number becomes text:
   formats, PUT(), PUTN, the PUT statement, the CAT functions, concatenation
   and SQL listings. Special missing values keep their letter. */
proc format;
  value nf 1='one';
  value of 1='one' other=[comma8.2];
  picture pc low-high='0009';
run;
%macro m(tag);
data _null_;
  x=.; a=.a; z=._; 
  length c $40;
  c=put(x,best8.); put "&tag best8 [" c $char12. "]";
  c=put(x,8.); put "&tag 8. [" c $char12. "]";
  c=put(x,8.2); put "&tag 8.2 [" c $char12. "]";
  c=put(x,yymmdd10.); put "&tag yymmdd [" c $char12. "]";
  c=put(x,date9.); put "&tag date9 [" c $char12. "]";
  c=put(x,datetime20.); put "&tag dt [" c $char22. "]";
  c=put(x,time8.); put "&tag time [" c $char12. "]";
  c=put(x,comma10.2); put "&tag comma [" c $char12. "]";
  c=put(x,dollar10.2); put "&tag dollar [" c $char12. "]";
  c=put(x,percent8.1); put "&tag percent [" c $char12. "]";
  c=put(x,z8.2); put "&tag z [" c $char12. "]";
  c=put(x,e10.); put "&tag e [" c $char12. "]";
  c=put(x,pvalue6.4); put "&tag pvalue [" c $char12. "]";
  c=put(x,negparen8.); put "&tag negparen [" c $char12. "]";
  c=put(x,hex8.); put "&tag hex [" c $char20. "]";
  c=put(x,roman8.); put "&tag roman [" c $char12. "]";
  c=put(x,words20.); put "&tag words [" c $char20. "]";
  c=put(x,nf8.); put "&tag userfmt [" c $char12. "]";
  c=put(x,of8.); put "&tag userother [" c $char12. "]";
  c=put(x,pc8.); put "&tag picture [" c $char12. "]";
  c=put(x,hhmm8.); put "&tag hhmm [" c $char12. "]";
  c=put(x,monyy7.); put "&tag monyy [" c $char12. "]";
  c=put(x,year4.); put "&tag year [" c $char12. "]";
  c=put(x,d8.); put "&tag d8 [" c $char12. "]";
  c=put(x,best.); put "&tag best. [" c $char14. "]";
  c=put(a,best8.); put "&tag dotA best8 [" c $char12. "]";
  c=put(z,best8.); put "&tag under best8 [" c $char12. "]";
  c=put(a,date9.); put "&tag dotA date9 [" c $char12. "]";
  c=put(x,best8. -l); put "&tag left [" c $char12. "]";
  c=putn(x,'best8.'); put "&tag putn best [" c $char12. "]";
  c=putn(x,'yymmdd10.'); put "&tag putn date [" c $char12. "]";
  c='['||x||']'; put "&tag concat " c $char30.;
  c=cats('[',x,']'); put "&tag cats " c $char30.;
  c=catx('|','[',x,a,']'); put "&tag catx " c $char30.;
  c=cat('[',x,']'); put "&tag cat " c $char30.;
  c=x; put "&tag assign [" c $char20. "]" ;
  c=left(x); put "&tag leftfn [" c $char20. "]" ;
  c=trim(x)||']'; put "&tag trimfn " c $char20. ;
  l=length(x); put "&tag length " l=;
  i=index(x,'.'); put "&tag index " i=;
  put "&tag putstmt [" x "]" a= z=;
  put "&tag putfmt [" x date9. "][" x 8.2 "][" x best8. "]";
  c=strip(put(x,comma8.))||'|'||strip(put(a,dollar8.))||'|'; put "&tag strip " c $char20.;
  mc=missing(put(x,yymmdd10.)); mn=missing(put(x,best8.)); put "&tag " mc= mn=;
  n=input('.',8.); c=put(n,best8.); put "&tag input [" c $char12. "]";
run;
%mend;
options missing=' ';
%m(BLANK)
options missing='*';
%m(STAR)
options missing='.';
%m(DOT)
%macro sqlm;
data t; x=.; y=.a; z=2; run;
proc sql; select x, y, z, cats('[',x,']') as c from t; quit;
%mend;
options missing=' ';
%sqlm
options missing='*';
%sqlm
