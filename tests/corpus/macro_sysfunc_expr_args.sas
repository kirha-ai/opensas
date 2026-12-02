/* BUG-sysfuncifc: a %SYSFUNC argument the function declares NUMERIC is a
   %SYSEVALF expression; a CHARACTER argument is literal text; a CAT-family
   argument is a number when it evaluates to one. opensas used to pass every
   non-number through as text, so `%sysfunc(ifc(2=2,yes,no))` was `no` with
   only a conversion NOTE.
   Every expected value is from SAS 9.4 (runs of 2026-12-02). */
%let e=;
data _null_;
  put "01 [%sysfunc(ifc(2=2,yes,no))] [%sysfunc(ifc(2=3,yes,no))] [%sysfunc(ifn(2=2,10,20))] [%sysfunc(ifn(1+1,10,20))]";
  put "02 [%sysfunc(abs(1-3))] [%sysfunc(max(1+1,3*2))] [%sysfunc(sqrt(2*8))] [%sysfunc(round(10/3,0.01))] [%sysfunc(mod(7+3,4))]";
  put "03 [%sysfunc(ifc(a=a,yes,no))] [%sysfunc(ifc(a=b,yes,no))] [%sysfunc(ifc(a<b,yes,no))] [%sysfunc(ifc(a=A,yes,no))]";
  put "04 [%sysfunc(ifc(2 gt 1,yes,no))] [%sysfunc(ifc(2>1 and 3>4,yes,no))] [%sysfunc(ifc(2>1 or 3>4,yes,no))] [%sysfunc(ifc(not 0,yes,no))]";
  put "05 [%sysfunc(ifc(.,yes,no,miss))] [%sysfunc(ifc(0,yes,no,miss))] [%sysfunc(ifc(1/0,yes,no,miss))] [%sysfunc(ifn(.a,1,2,3))]";
  put "06 [%sysfunc(ifc(1<2<3,yes,no))] [%sysfunc(ifc(3<2<1,yes,no))] [%sysfunc(ifn(5>3>1,1,2))] [%sysfunc(ifn(10<9,1,2))] [%sysfunc(ifn(10<9a,1,2))]";
  put "07 [%sysfunc(ifc(&e=,yes,no))] [%sysfunc(ifc(&e= or 1,yes,no))] [%sysfunc(ifc(x&e=x,yes,no))] [%sysfunc(ifc(abc ne,y,n))]";
  put "08 [%sysfunc(ifc(new york=new york,y,n))] [%sysfunc(ifc(a b = a c,y,n))] [%sysfunc(ifc(ab c=ab  c,y,n))] [%sysfunc(ifc(2=two,y,n))]";
  put "09 [%sysfunc(ifc(0.1+0.2=0.3,y,n))] [%sysfunc(ifc(1e1=10,y,n))] [%sysfunc(ifn(1d3=1000,1,2))] [%sysfunc(abs(10x))]";
  put "10 [%sysfunc(ifn(2 eq 2 and (1 lt 2),1,2))] [%sysfunc(ifn('01jan2020'd>0,1,2))] [%sysfunc(abs('01jan1960'd-5))] [%sysfunc(mdy(1+1,3,2020))]";
  put "11 [%sysfunc(putn(7-2*3,best.))] [%sysfunc(putn(-2**2,best.))] [%sysfunc(putn(2**-1,best.))] [%sysfunc(putn(1+1,z5.))]";
  /* character arguments stay literal */
  put "12 [%sysfunc(ifc(2=2,1+1,no))] [%sysfunc(ifc(1,2=2,no))] [%sysfunc(choosec(1+1,a,b,c))] [%sysfunc(choosec(2,1+1,2+2))]";
  put "13 [%sysfunc(length(1+1))] [%sysfunc(upcase(a=a))] [%sysfunc(tranwrd(1+1,+,2=2))] [%sysfunc(reverse(010))] [%sysfunc(compress(1+1,+))]";
  put "14 [%sysfunc(substr(abcdef,1+1,2))] [%sysfunc(repeat(ab,1+1))] [%sysfunc(substr(1+1=2,2))] [%sysfunc(inputc(1+1,$3.))]";
  put "15 [%sysfunc(find(abcabc,b,2+1))] [%sysfunc(find(abcabc,B,i))] [%sysfunc(whichc(1+1,a,1+1))] [%sysfunc(whichn(1+1,5,2))]";
  /* either type */
  put "16 [%sysfunc(cats(1+1,b))] [%sysfunc(catx(-,1+1,2=2))] [%sysfunc(cats(b+1,x))] [%sysfunc(cats(abc def,x))] [%sysfunc(cats(a=a,b))]";
  put "17 [%sysfunc(intnx(month,'15jan2020'd,1+1))] [%sysfunc(intck(day,0,10-3))] [%sysfunc(choosen(2=2,7,8,9))] [%sysfunc(sum(1,2=2,3>1))]";
run;
