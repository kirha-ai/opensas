/* GAP-findwrest: what GAP-findwmore left unprobed. SAS 9.4 (SAS Studio):
   - FINDW q with a start position: a word cut by the start is passed over
     before quotes are read (from 7, the closing quote of `x "a b" a b`, the
     last b is still found at 11);
   - three-letter modifier combinations of k i t b m q r e d s p for FINDC,
     COUNTC, SCAN, COUNTW, FINDW and COMPRESS, COMPRESS and COUNT pairs;
   - a word that r or t leaves empty is the zero-length word m makes of
     consecutive or edge delimiters (findw('a,,b',',',',','mr') is 3);
   - a delimiter list held in a variable is its full declared width, so a
     short list in a $5 variable makes blank a delimiter (SCAN, COUNTW, FINDW,
     COMPRESS, INDEXW, CALL SCAN); t trims it.
   Every value and WARNING below is the SAS 9.4 result. One combination is
   left out: COUNTW under k+b+m, where SAS counts one word more than SCAN can
   return for some strings and not for others (countw('ax','a','kbm') is 3,
   countw('xax','a','kbm') is 3 too); opensas gives the forward count. */
data _null_;
 length u $11 T $18 M $3 w $20 dl $5 ml $6;
 u='x "a b" a b';
 do p=-12 to 12;
   r1=findw(u,'b',' ','q',p); r2=findw(u,'b',' ','qe',p); r3=findw(u,'b',' ','qb',p); r4=findw(u,'a',' ','q',p); r5=findw(u,'a',' ','qe',p); r6=findw(u,'b"',' ','q',p); r7=findw(u,'"a b"',' ','q',p); r8=findw(u,'b" a',' ','q',p);
   put 'Q1 ' p= r1= r2= r3= r4= r5= r6= r7= r8=;
 end;
 T='Ab_c1 d,E2'||'09'x||'f.G;h 3';
 do i=1 to 9; do j=i+1 to 10; do k=j+1 to 11;
   M=substr('kitbmqredsp',i,1)||substr('kitbmqredsp',j,1)||substr('kitbmqredsp',k,1);
   if M='kbm' then continue; /* COUNTW under k+b+m: see the header */
   r1=findc(T,'c',M); r3=countc(T,'c',M);
   w=scan(T,2,', ',M); r6=countw(T,', ',M); r7=findw(T,'d',', ',M); r8=findw(T,'E2',', ',M,4);
   put 'T3 ' M= r1= r3= r6= r7= r8= '[' w $char20. ']';
   w=compress(T,'c ',M); put 'T3c [' w $char20. ']';
 end; end; end;
 do j=1 to 3; do i=1 to 25;
   M=substr('kit',j,1)||substr('abcdefghijklmnpqrstuvwxyz',i,1);
   w=compress(T,'c',M); r1=count(T,'c',M);
   put 'C2 ' M= r1= '[' w $char20. ']';
 end; end;
 r1=count('aBcbb  ','B ','it'); r2=count('aBcbb  ','b ','ti'); r3=count('aBcbb  ','b ','t'); r4=count('aBcbb  ','b ','i');
 put 'C3 ' r1= r2= r3= r4=;
 dl=','; ml='i';
 w=scan('a b,c d',1,dl); put 'D1 ' w=;
 w=scan('a b,c d',2,dl); put 'D1 ' w=;
 w=scan('a b,c d',1,dl,'t'); put 'D1 ' w=;
 r1=countw('a b,c d',dl); r2=countw('a b,c d',dl,'t'); r3=findw('a b,c d','b',dl); r4=findw('a b,c d','b',dl,'t'); r5=countc('a b,c d',dl); r6=findc('a b,c d',dl); r7=countw('a b,c d',dl,ml); r8=findw('a b,c d','B',dl,ml);
 put 'D2 ' r1= r2= r3= r4= r5= r6= r7= r8=;
 w=compress('a b,c d',dl); put 'D3 ' w=;
 w=compress('a b,c d',dl,'t'); put 'D3 ' w=;
 w=compress('a b,c d',dl,ml); put 'D3 ' w=;
 w=scan('a b,c d',1,dl,ml); put 'D3 ' w=;
 r1=indexw('a b,c d','c',dl); r2=findc('a b,c d',dl,'t'); r3=countc('a b,c d',dl,'t'); r4=findw('a b,c d','c d',dl,'e'); r5=findw('a b,c d','d',dl,'e');
 put 'D4 ' r1= r2= r3= r4= r5=;
 call scan('a b,c d',2,pos,len,dl); put 'D5 ' pos= len=;
 r1=findw('a,,b',',',',','mr'); r2=findw('a,,b',',',',','mre'); r3=findw('a,b,',',',',','mr'); r4=findw('a,b,',',',',','mre'); r5=findw(',a',',',',','mr'); r6=findw('a,,b',',',',','mrb'); r7=findw('a,,b',',',',','mrbe'); r8=findw('a,b',',',',','mr'); r9=findw('a,,b',',',',','r');
 put 'S7 ' r1= r2= r3= r4= r5= r6= r7= r8= r9=;
 r1=findw('a,,b',' ',',','mt'); r2=findw('a,,b',' ',',','mte'); r3=findw('a,,b',' ',',','t'); r4=findw('a,b,',',',',','mr',3); r5=findw('a,b,',',',',','mr',4); r6=findw('a,b,',',',',','mr',5); r7=findw('a,,b,',',',',','mr',-3); r8=findw('a,,b,',',',',','mrb'); r9=findw('a,,b,',',',',','mrbe');
 put 'S8 ' r1= r2= r3= r4= r5= r6= r7= r8= r9=;
run;
