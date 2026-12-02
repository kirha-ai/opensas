/* GAP-sysfuncmore: %SYSEVALF uses the evaluator of %SYSFUNC numeric
   arguments: AND/OR/NOT, character comparisons, results written as BEST32.
   writes them (at most 16 characters of a non-integer, cut not rounded), a
   lone operand returned as written, INTEGER/CEIL/FLOOR with the 1e-12 fuzz.
   Also: a blank quoted by %STR stays in a %SYSFUNC argument, and an output
   format without a width uses the format's default width.
   Every expected value is from SAS 9.4 (runs of 2026-12-02). */
data _null_;
  put "01 [%sysevalf(1/3)] [%sysevalf(2/3)] [%sysevalf(-1/3)] [%sysevalf(22/7)] [%sysevalf(1000/3)]";
  put "02 [%sysevalf(1e15/3)] [%sysevalf(1e16/3)] [%sysevalf(1e20/3)] [%sysevalf(2**60)] [%sysevalf(1e300*10)]";
  put "03 [%sysevalf(0.1/3)] [%sysevalf(0.001/3)] [%sysevalf(1e-5/3)] [%sysevalf(-1e-5/3)] [%sysevalf(1e-100/3)]";
  put "04 [%sysevalf(0.7+0.1)] [%sysevalf(4.35*100)] [%sysevalf(1.1*1.1)] [%sysevalf(1-0.9)] [%sysevalf(3.3/1.1)] [%sysevalf(3*(1/3))]";
  put "05 [%sysevalf(1+8e-15)] [%sysevalf(1+1e-14)] [%sysevalf(10+1e-13)] [%sysevalf(1-1e-15)] [%sysevalf(1e15+0.3)] [%sysevalf(123456789.123456789*1)]";
  put "06 [%sysevalf(1e-7)] [%sysevalf(1e-7*1)] [%sysevalf(1E5)] [%sysevalf(1e5*1)] [%sysevalf(005.50)] [%sysevalf(5.)] [%sysevalf(.a)] [%sysevalf( 5 )] [%sysevalf(- 5)] [%sysevalf(10x)]";
  put "07 [%sysevalf(a=a)] [%sysevalf(a<b)] [%sysevalf(2>1 and 3>4)] [%sysevalf(not 0)] [%sysevalf(1 2 = 1 2)] [%sysevalf('a'='a')] [%sysevalf(abc ne)] [%sysevalf(.a=.a)] [%sysevalf(._<.)]";
  put "08 [%sysevalf(10/3,integer)] [%sysevalf(-10/3,integer)] [%sysevalf(10/3,ceil)] [%sysevalf(-10/3,ceil)] [%sysevalf(10/3,floor)] [%sysevalf(-10/3,floor)] [%sysevalf(10/3,boolean)] [%sysevalf(.,boolean)]";
  put "09 [%sysevalf(3-1e-12,integer)] [%sysevalf(3-1e-11,integer)] [%sysevalf(2.9999999999999,ceil)] [%sysevalf(3.0000000000001,floor)] [%sysevalf(1e20,integer)] [%sysevalf(-0.5,ceil)] [%sysevalf(1e16/3,ceil)]";
  put "10 [%sysevalf('01jan2020'd+1)] [%sysevalf(1.5>1.2)] [%sysevalf(2 ** 3)] [%sysevalf(7/2)] [%sysevalf(12345678901234567890*1)]";
  put "11 [%sysfunc(scan(a+b c+d,2,%str( )))] [%sysfunc(scan(%str( a b ),1,%str( )))] [%sysfunc(upcase(%str( ab )))] [%sysfunc(length(%str( ab )))] [%sysfunc(length( ab ))] [%sysfunc(left(%str( ab )))] [%sysfunc(trim(%str( ab )))]";
  put "12 [%sysfunc(compress(a b c,%str( b)))] [%sysfunc(countw(a b c,%str( )))] [%sysfunc(find(a b,%str( )))] [%sysfunc(substr(%str( abc),2,2))] [%sysfunc(index(%str( abc),b))] [%sysfunc(cats(%str( a ),b))]";
  put "13 [%sysfunc(ifc(2=2,yes,no),$upcase.)] [%sysfunc(ifc(1,abcdefghijkl,no),$upcase.)] [%sysfunc(ifc(1,abcdefghijkl,no),$upcase5.)] [%sysfunc(ifc(1,abc,no),$upcase20.)] [%sysfunc(ifc(1,abc,no),$char.)] [%sysfunc(ifc(1,abc,no),$10.)] [%sysfunc(ifc(1,abc,no),$.)]";
run;
