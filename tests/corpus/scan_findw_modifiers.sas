/* GAP-scanmore: invalid modifier letters of COUNT/COUNTC/FINDC/COMPRESS/FINDW are a
   WARNING and ignored (the call still returns its value); FINDW takes the b, m, q
   and r modifiers and a negative start position; SCANQ takes (and ignores) a
   fourth argument; SCAN/SCANQ reject a missing or fractional count and SCAN a zero
   count (BUG-scanfnarg). Expected values measured on SAS 9.4 (SAS Studio). */
data _null_;
 length w $20;
 r1=count('abcabc','b','z'); r2=countc('abcabc','b','z'); r3=findc('abcabc','b','zi'); w=compress('a b c','b','q'); r4=findw('a bb c','bb',' ','z'); r5=count('abcabc','b','ii'); r6=countc('abcabc','b','zz');
 put 'A1 ' r1= r2= r3= w= r4= r5= r6=;
 w=scanq('a "b c" d',2,' ','z'); put 'A2 ' w=;
 w=scanq('a  b',2,' ','m'); put 'A3 ' w=;
 w=scan('a  b',2,' ','m'); put 'A4 ' w=;
 _error_=0; w=scan('a b c',1.5); put 'A5 ' w= _error_=;
 _error_=0; w=scan('a b c',0); put 'A6 ' w= _error_=;
 _error_=0; w=scanq('a b c',0); put 'A7 ' w= _error_=;
 _error_=0; w=scanq('a b c',.); put 'A8 ' w= _error_=;
 _error_=0; w=scan('a b c',-1); put 'A9 ' w= _error_=;
 r=findw('a bb c','bb',' ','',.); put 'A10 ' r=;
 r=findw('a bb c','bb',' ','',100); put 'A11 ' r=;
 r=findw('a bb c','bb',' ','',-100); put 'A12 ' r=;
 r=findw('a,bb,c',',bb,',',','r'); put 'A13 ' r=;
 r=findw('a bb c',' bb ',',','r'); put 'A14 ' r=;

 s='bb a bb c bb';
 r1=findw(s,'bb',' ','',2); r2=findw(s,'bb',' ','',-12); r3=findw(s,'bb',' ','',-6); r4=findw(s,'bb',' ','',-5); r5=findw(s,'bb',-12); r6=findw(s,'bb',' ','b'); r7=findw(s,'bb',' ','b',-7); r8=findw(s,'bb',' ','b',6); r9=findw(s,'bb',' ','be'); r10=findw(s,'bb',' ','e',-12);
 put 'B1 ' r1= r2= r3= r4= r5=;
 put 'B2 ' r6= r7= r8= r9= r10=;
 t='a,,bb,,c';
 m1=findw(t,'bb',',','e'); m2=findw(t,'bb',',','em'); m3=findw(t,'bb',',','m'); m4=findw(t,'c',',','em'); m5=findw(t,'',',','m'); m6=findw(t,' ',',','m');
 put 'B3 ' m1= m2= m3= m4= m5= m6=;
 u='x "a b" a b';
 q1=findw(u,'a b',' ','q'); q2=findw(u,'"a b"',' ','q'); q3=findw(u,'b',' ','q'); q4=findw(u,'b',' ','eq'); q5=findw(u,'"a',' ','q'); q6=findw(u,'a',' ','q'); q7=findw(u,'a',' ','qe');
 put 'B4 ' q1= q2= q3= q4= q5= q6= q7=;
 v='  a  bb  ';
 r11=findw(v,'bb',' ','r'); r12=findw(v,'bb',' ','re'); r13=findw(v,' bb',' ','r'); r14=findw(v,'bb ',' ','r'); r15=findw(v,' bb ',' ','r'); r16=findw(v,'bb ',' ',''); r17=findw(v,' bb',' ','');
 put 'B5 ' r11= r12= r13= r14= r15= r16= r17=;
 w="a 'b c' d";
 w1=findw(w,"'b c'",' ','q'); w2=findw(w,'d',' ','qe'); w3=findw(w,'c',' ','q');w4=findw(w,'c',' ','');
 put 'B6 ' w1= w2= w3= w4=;
 x='a-b-c';
 x1=findw(x,'b','-','b'); x2=findw(x,'b','-','bt'); x3=findw(x,'c','-','p'); x4=findw(x,'c','-','s');x5=findw(x,'a',' ','mb');
 put 'B7 ' x1= x2= x3= x4= x5=;
 sq7=scanq('a  b',2,' ','m'); 
 put 'B9 ' sq7=;
run;
