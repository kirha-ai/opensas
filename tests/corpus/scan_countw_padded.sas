/* GAP-findwmore: SCAN and COUNTW read a character variable at its full declared
   width, so its trailing blanks are a word of their own when blank is no
   delimiter. SAS 9.4 (SAS Studio): with x $10 = 'a,b,', countw(x,',') is 3 (2 for
   the literal, 2 under t), scan(x,-1,',') is the 6 blanks and scan(x,3,',') has
   length 6; with x = 'a b', scan(x,1,',') is `a b` and its 7 blanks and
   countw(x,'b') is 2. */
data _null_;
 length x $10 w $30;
 x='a,b,';
 r1=countw(x,','); r2=countw('a,b,',','); r3=countw(x,',','t'); r4=countw(x,',','m'); r5=countw(x,',','mt'); r6=lengthc(scan(x,2,',')); r7=lengthc(scan(x,-1,',')); r8=lengthc(scan(x,3,','));
 put 'R5 ' r1= r2= r3= r4= r5= r6= r7= r8=;
 w=cat('[',scan(x,-1,','),']'); put 'R6 ' w=;
 w=cat('[',scan(x,2,','),']'); put 'R6 ' w=;
 w=cat('[',scan(x,-1,',','t'),']'); put 'R6 ' w=;
 x='a b';
 w=cat('[',scan(x,2),']'); put 'R6 ' w=;
 w=cat('[',scan(x,1,','),']'); put 'R6 ' w=;
 r1=findw(x,'b',','); r2=findw(x,'a b',','); r3=findw(x,'a b',',','t'); r4=findw(x,'b',' ','e'); r5=countw(x); r6=countw(x,'b');
 put 'R7 ' r1= r2= r3= r4= r5= r6=;
run;
