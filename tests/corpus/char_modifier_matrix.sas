/* GAP-findwmore: every modifier letter (and digit) of FINDC, COUNTC, COUNT,
   SCAN, COUNTW, FINDW and COMPRESS, alone and paired with k i t b m q r e v.
   SAS 9.4: K is not a COUNTC modifier (WARNING, ignored; V inverts); V is K in
   FINDC and FINDW; T trims the COMPRESS source and list; I folds the listed
   characters only, never a class another modifier adds; FINDW's e does not
   count a word cut by the start position. Every value and WARNING below is the
   SAS 9.4 (SAS Studio) result. o is in o_modifier_once.sas. */
data _null_;
 length T $18 L $1 M $2 w $20;
 T='Ab_c1 d,E2'||'09'x||'f.G;h 3';
 do i=1 to 35;
   L=substr('abcdefghijklmnpqrstuvwxyz0123456789',i,1);
   r1=findc(T,'c',L); r2=findc(T,'c',L,-18); r3=countc(T,'c',L); r4=count(T,'c',L);
   w=scan(T,2,',',L); r6=countw(T,',',L); r7=findw(T,'d',',',L); r8=findw(T,'E2',',',L,4);
   put 'M1 ' L= r1= r2= r3= r4= r6= r7= r8= '[' w $char20. ']';
   w=compress(T,'c',L); put 'M1c [' w $char20. ']';
 end;
 do j=1 to 9;
  do i=1 to 25;
   M=substr('kitbmqrev',j,1)||substr('abcdefghijklmnpqrstuvwxyz',i,1);
   r1=findc(T,'c',M); r3=countc(T,'c',M);
   w=scan(T,2,',',M); r6=countw(T,',',M); r7=findw(T,'d',',',M); r8=findw(T,'E2',', ',M,4);
   put 'M2 ' M= r1= r3= r6= r7= r8= '[' w $char20. ']';
  end;
 end;
run;
data _null_;
 length x $10 w $40;
 x='a b';
 r1=findw('ab1cd2ef','cd','abcdef','k'); r2=findw('ab1cd2ef','cd','abcdef','v'); r3=findw('ab1cd2ef','cd','12','v'); r4=findw('ab1cd2ef','cd','abcdef','kv'); r5=findw('ab1cd2ef','cd','12','ve'); r6=findw('ab1cd2ef','1','abcdef','v');
 put 'R1 ' r1= r2= r3= r4= r5= r6=;
 w=cat('[',compress('ab  ','b ','t'),']'); put 'R8 ' w=;
 w=cat('[',compress('ab  ','b '),']'); put 'R8 ' w=;
 w=cat('[',compress('ab  c ','b ','kt'),']'); put 'R8 ' w=;
 w=cat('[',compress('ab  c ',' ','t'),']'); put 'R8 ' w=;
 w=cat('[',compress(x,'a ','t'),']'); put 'R8 ' w=;
 w=cat('[',compress(x,'a','t'),']'); put 'R8 ' w=;
 w=cat('[',compress(x,'a '),']'); put 'R8 ' w=;
 w=scan('aXbxc',2,'x','i'); put 'R9 ' w=; w=scan('aBcbd',2,'b','il'); put 'R9 ' w=; w=scan('aBcbd',2,'B','iu'); put 'R9 ' w=; w=scan('aBcbd',1,'','il'); put 'R9 ' w=; w=scan('aBcbd',1,'','ik'); put 'R9 ' w=;
 r1=countw('aBcbd','','il'); r2=countw('aBcbd','b','ik'); r3=findw('aBcbd','B','','l'); r4=findw('aBcbd','B','','li'); r5=findw('aBcbd','b','','l'); r6=findw('aBcbd','b','','li'); r7=findc('aBcbd','','lik'); r8=countc('aBcbd','','li'); r9=findc('aBcbd','b','ki');
 put 'R10 ' r1= r2= r3= r4= r5= r6= r7= r8= r9=;
 r1=findc('abc','b','kv'); r2=findc('abc','a','v'); r3=findc('abc','c','vb'); r4=countc('abc','b','v'); r5=countc('abc','b','vv'); r6=countc('abc ','b','vt'); r7=countc('abcb','b','b'); r8=countc('aBcb','b','iv');
 put 'R11 ' r1= r2= r3= r4= r5= r6= r7= r8=;
 w=cat('[',compress('aBcbd1','b','il'),'|',compress('aBcbd1','B','iu'),'|',compress('aBcbd1','','ilk'),'|',compress('aBcbd1','d','ik'),']'); put 'N1 ' w=;
 r1=findc('aBc','b','iv'); r2=findc('aBc','ab','ik'); r3=countc('aBc','b','iv'); r4=findc('abc','c','v',-3); r5=findc('abc','',  'vl'); r6=countc('ab1','','vl');
 put 'N3 ' r1= r2= r3= r4= r5= r6=;
run;
