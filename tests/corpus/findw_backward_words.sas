/* GAP-findwmore: FINDW read backward (b, or a negative start position) with a
   word that holds delimiters or is blank, and the e word number. SAS 9.4: the
   word only has to be bounded by a delimiter or an edge of the STRING (a word
   cut by the start position is no word); backward, it must end at or before
   |start|; b with a positive start beyond the string is 0. Under e the complete
   words scanned are counted, a word cut by the start position is not, and the
   searched word is tried where a scanned word starts (backward: ends), so a
   word of delimiters only has no number. Every value is the SAS 9.4 result. */
data _null_;
 length s $14 s2 $9;
 s='ab cd ab cd ef'; s2='a  b   c';
 do p=-16 to 16;
   r1=findw(s,'ab cd',' ',p); r2=findw(s,'ab cd',' ','b',p); r3=findw(s,'ab cd',' ','e',p); r4=findw(s,'ab cd',' ','be',p);
   r5=findw(s,'cd ',' ',p); r6=findw(s,' cd',' ','b',p); r7=findw(s,'cd  ef',' ','b',p);
   put 'B1 ' p= r1= r2= r3= r4= r5= r6= r7=;
 end;
 do p=-10 to 10;
   r1=findw(s2,' ',' ',p); r2=findw(s2,' ',' ','b',p); r3=findw(s2,'  ',' ',p); r4=findw(s2,'  ',' ','b',p);
   r5=findw(s2,'   ',' ','b',p); r6=findw(s2,' ',' ','be',p); r7=findw(s2,' ',' ','e',p); r8=findw(s2,' ',' ','bm',p); r9=findw(s2,' ',' ','m',p);
   put 'B2 ' p= r1= r2= r3= r4= r5= r6= r7= r8= r9=;
 end;
 r1=findw(s,'ab cd',' ','b'); r2=findw(s,'ab cd',' ','be'); r3=findw(s,'cd ab',' ','b'); r4=findw(s,'cd ab',' ','be'); r5=findw(s,'AB CD',' ','bi'); r6=findw(s,'d a',' ','b');
 put 'B3 ' r1= r2= r3= r4= r5= r6=;
 r1=findw(s2,' ',' ','b'); r2=findw(s2,'  ',' ','b'); r3=findw(s2,'   ',' ','b'); r4=findw(s2,'    ',' ','b'); r5=findw(s2,' ',' ','be'); r6=findw(s2,'b  ',' ','b'); r7=findw(s2,' b',' ','b');
 put 'B4 ' r1= r2= r3= r4= r5= r6= r7=;
 r1=findw('a,b c,d,b c','b c',',','b'); r2=findw('a,b c,d,b c','b c',',','be'); r3=findw('a,b c,d,b c',' ',',','b'); r4=findw('a, ,d','  ',',','b'); r5=findw('a, ,d',' ',',','b'); r6=findw('a, ,d',' ',',','be'); r7=findw('a, ,d',' ',',','e');
 put 'B5 ' r1= r2= r3= r4= r5= r6= r7=;
 r1=findw('x "a b" a b','a b',' ','bq'); r2=findw('x "a b" a b','a b',' ','bqe'); r3=findw('a,,b c,,d','b c',',','bm'); r4=findw('a,,b c,,d','b c',',','bme'); r5=findw('a,,b c,,d','b c',',','me'); r6=findw('a,,b,c,,d','b,c',',','bme'); r7=findw('a,,b,c,,d','b,c',',','me');r8=findw('a,,b,c,,d',',b,c,',',','ber');
 put 'B6 ' r1= r2= r3= r4= r5= r6= r7= r8=;
 r1=findw('ab cd ab cd  ','ab cd',' ','bt'); r2=findw('ab cd ab cd  ','ab cd  ',' ','bt'); r3=findw('ab cd ab cd  ','cd  ',' ','b'); r4=findw('ab cd ab cd  ','cd  ',' ','be'); r5=findw('   ',' ',' ','b'); r6=findw('   ','   ',' ','b'); r7=findw('',' ',' ','b'); r8=findw('   ','  ',' ','be');
 put 'B7 ' r1= r2= r3= r4= r5= r6= r7= r8=;
 r1=findw('abc def','bc',' ',2); r2=findw('abc def','de',' ',-5); r3=findw('ab cd ab','b cd',' ',2); r4=findw('abc def','def',' ','e',2); r5=findw('abc def ghi','abc',' ','e',-9); r6=findw('abc def ghi','abc',' ','e',-8); r7=findw('abc def ghi','abc',' ','e',-7); r8=findw('abc def','ab',' ',-2); r9=findw('ab cd ab','ab c',' ',-4);
 put 'R2 ' r1= r2= r3= r4= r5= r6= r7= r8= r9=;
 r1=findw('  a  bb  ',' bb',' ','e'); r2=findw('  a  bb  ','bb ',' ','e'); r3=findw('  a  bb  ',' bb ',' ','e'); r4=findw('  a  bb  ','bb ',' ','be'); r5=findw('  a  bb  ',' bb',' ','be'); r6=findw('  a  bb  ','a  bb',' ','e'); r7=findw('  a  bb  ','a  bb',' ','be'); r8=findw('a bb c','bb',' ','e',3); r9=findw('a bb c','c',' ','e',3);
 put 'R3 ' r1= r2= r3= r4= r5= r6= r7= r8= r9=;
 r1=findw('bb a bb','bb',' ','b',7); r2=findw('bb a bb','bb',' ','b',8); r3=findw('bb a bb','bb',' ','b',20); r4=findw('bb a bb','bb',' ',8); r5=findw('bb a bb','bb',' ','b',-20); r6=findw('bb a bb','bb',' ','be',6); r7=findw('bb a bb','bb',' ','be',20); r8=findw('bb a bb','a',' ','be',6); r9=findw('bb a bb','a',' ','e',2);
 put 'R4 ' r1= r2= r3= r4= r5= r6= r7= r8= r9=;
 r1=findw('',' ',' ','b'); r2=findw('a,,bb',',bb',',','em'); r3=findw('a,,bb',',bb',',','m'); r4=findw('a,,bb','',',','em'); r5=findw(' ',' ',' '); r6=findw('a,,bb',' ',',','em'); r7=findw('a, ,bb','',',','e');
 put 'N2 ' r1= r2= r3= r4= r5= r6= r7=;
run;
