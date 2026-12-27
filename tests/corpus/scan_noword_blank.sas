/* GAP-findwrest: a SCAN that finds no word returns ONE blank. SAS 9.4 (SAS
   Studio): cat('[',scan('a b',2,','),']') and the || form are `[ ]`, LENGTHC of
   it is 1 (LENGTHN 0); under m or r, from SCANQ, and in %SYSFUNC / %SCAN there
   is nothing (`[]`). CATS / CATT / CATX strip it. In PROC SQL it is the same
   blank. Every value below is the SAS 9.4 result. */
data _null_;
 length w $40 a $5;
 w=cat('[',scan('a b',2,','),']'); put 'E1 ' w=;
 w=cats('[',scan('a b',2,','),']'); put 'E2 ' w=;
 w=catt('[',scan('a b',2,','),']'); put 'E3 ' w=;
 w=catx('-','x',scan('a b',2,','),'y'); put 'E4 ' w=;
 w='['||scan('a b',2,',')||']'; put 'E5 ' w=;
 c=scan('a b',2,','); lc=lengthc(c); vl=vlength(c); put 'E6 ' lc= vl=;
 a=scan('a b',2,','); lc=lengthc(a); put 'E7 ' lc=;
 l1=lengthc(scan('a b',2,',')); l2=lengthn(scan('a b',2,',')); l3=length(scan('a b',2,',')); put 'E8 ' l1= l2= l3=;
 w=cat('[',scan('',1),']'); put 'E9 ' w=;
 w=cat('[',scan('a b',5),']'); put 'E10 ' w=;
 w=cat('[',scan('a,,b',2,',','m'),']'); put 'E11 ' w=;
 w=cat('[',scan('a b',-5),']'); put 'E12 ' w=;
 w=cat('[',scanq('a b',5),']'); put 'E13 ' w=;
 w=cat('[',trimn(' '),']'); put 'E14 ' w=;
 w=cat('[',compress('aaa','a'),']'); put 'E15 ' w=;
 w=cat('[',scan('a b',2,',','r'),']'); put 'E16 ' w=;
 w=cat('[',scan(',,',1,','),']'); put 'E17 ' w=;
 w=cat('[',scan('a,,b',2,',','mr'),']'); put 'E18 ' w=;
 w=cat('[',substrn('abc',2,0),']'); put 'E19 ' w=;
 w=cat('[',strip(' '),']'); put 'E20 ' w=;
 w=cat('[',scan('a b',2,',')||scan('a b',3,','),']'); put 'E21 ' w=;
 w=cat('[',scan(trimn(' '),1),']'); put 'E22 ' w=;
 w=cat('[',scan('a, ,b',2,','),']'); put 'E23 ' w=;
 w=cat('[',scan('a,,b',-2,',','m'),']'); put 'E24 ' w=;
 w=cat('[',compress(' '),']'); put 'E25 ' w=;
 w=cat('[',tranwrd('a','a',''),']'); put 'E26 ' w=;
 w=cat('[',transtrn('a','a',trimn('')),']'); put 'E27 ' w=;
 w=cat('[',prxchange('s/a//',-1,'a'),']'); put 'E28 ' w=;
 w=cat('[',dequote('""'),']'); put 'E29 ' w=;
run;
%put S3 [%sysfunc(scan(a b,5))] [%scan(a b,5)] [%qscan(a b,5)] [%sysfunc(scan(a b,5,%str(,)))];
data t; c='a'; run;
proc sql;
 select c, cat('[',scan('a b',2,','),']') as e1, lengthc(scan('a b',2,',')) as e2 from t;
quit;
