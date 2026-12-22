/* GAP-findwmore: the o modifier. SAS 9.4 processes the character-list and
   modifier arguments of FINDC / COUNTC / FINDW / SCAN / COUNTW / COMPRESS once:
   from the first call that carries o, the call site keeps both for the rest of
   the step (across iterations and observations, in a WHERE too), and an invalid
   letter is warned about once. The string, the FINDW word and a start position
   are still read at every call. COUNT takes o without a warning and keeps
   nothing. Every value and WARNING below is the SAS 9.4 (SAS Studio) result. */
data _null_;
 length c $1 d $1 m $3 w $10;
 do i=1 to 3;
   c=substr('abc',i,1); d=substr(',; ',i,1);
   r1=findc('xaybzc',c,'o');
   r2=countc('aabbbc',c,'o');
   r3=count('aabbbc',c,'o');
   r4=findw('a b c',c,' ','o');
   w=scan('a,b;c d',1,d,'o');
   r6=countw('a,b;c d',d,'o');
   r7=findw('a,b;c d','b',d,'o');
   put 'O1 ' i= r1= r2= r3= r4= w= r6= r7=;
   w=compress('abcabc',c,'o'); put 'O2 ' i= w=;
 end;
 do i=1 to 3;
   m=scan('o oi ok',i,' ');
   r1=findc('ABCabc','b',m);
   r2=countc('ABCabc','b',m);
   r3=count('ABCabc','b',m);
   r4=findw('A B a b','b',' ',m);
   w=scan('AxBxa',1,'X',m);
   r6=countw('AxBxa','X',m);
   put 'O3 ' i= m= r1= r2= r3= r4= w= r6=;
 end;
 do i=1 to 3;
   m=scan('io o ko',i,' ');
   r1=findc('ABCabc','b',m);
   r2=countc('ABCabc','b',m);
   r3=count('ABCabc','b',m);
   r4=findw('A B a b','b',' ',m);
   w=scan('AxBxa',1,'X',m);
   r6=countw('AxBxa','X',m);
   put 'O4 ' i= m= r1= r2= r3= r4= w= r6=;
 end;
 /* o with the string changing only: must follow */
 do i=1 to 2;
   w=ifc(i=1,'xxa','axx');
   r1=findc(w,'a','o'); r2=countc(w,'ax','o'); r3=findw(w,'axx',' ','o');
   put 'O5 ' i= r1= r2= r3=;
 end;
run;
/* a second step: is the frozen list per step? */
data _null_;
 do c='c','a';
   r1=findc('xaybzc',c,'o'); r2=countc('aabbbc',c,'o');
   put 'O6 ' c= r1= r2=;
 end;
 do c='b','a';
   r1=findc('xaybzc',c,'o'); r2=countc('aabbbc',c,'o');
   put 'O7 ' c= r1= r2=;
 end;
run;
/* across observations */
data t; input c $ m $; datalines;
a o
b oi
C o
;
data _null_; set t;
 r1=findc('xaybzcC',c,'o'); r2=countc('aabbbcC',c,'o'); r3=findc('xaybzcC',c,m); r4=countc('aabbbcC',c,m);
 w=scan('1a2b3c4C5',1,c,'o'); r5=countw('1a2b3c4C5',c,m);
 put 'O8 ' c= m= r1= r2= r3= r4= w= r5=;
run;
data t; input c $ m $; datalines;
a o
b oi
C o
;
data _null_;
 length m $3 c $1 w $12;
 do i=1 to 4;
   m=scan('i o i ik',i,' ');
   r1=findc('ABCabc','b',m); r2=countc('ABCabc','b',m); r4=findw('A B a b','b',' ',m);
   w=scan('AxBxa',1,'X',m); r6=countw('AxBxa','X',m); r7=count('ABCabc','b',m);
   put 'P1 ' i= m= r1= r2= r4= w= r6= r7=;
   w=compress('ABCabc','b',m); put 'P1c ' w=;
 end;
 do i=1 to 3;
   r1=findc('abc','b','oz'); r2=countc('abc','b','oz'); r3=findw('a b','b',' ','oz');
   w=scan('a b',1,' ','oz'); r4=countw('a b',' ','oz'); r5=count('abc','b','oz');
   put 'P2 ' i= r1= r2= r3= w= r4= r5=;
   w=compress('abc','b','oz'); put 'P2c ' w=;
 end;
 /* start position is not a character argument */
 do i=1 to 3;
   r1=findc('abcabcabc','b','o',i*2); r2=findw('b a b a b','b',' ','o',i*2); r3=findc('abcabcabc','b',i*2,'o');
   put 'P3 ' i= r1= r2= r3=;
 end;
 /* t and the frozen list */
 length cl $4;
 do i=1 to 2;
   cl=ifc(i=1,'b','c');
   r1=findc('a cb',cl,'ot'); r2=countc('a cb',cl,'ot'); r3=findc('a cb',cl,'o'); r4=countc('a cb',cl,'o');
   put 'P4 ' i= r1= r2= r3= r4=;
 end;
 /* the first call has no o: nothing is frozen until o is seen */
 do i=1 to 4;
   c=substr('abca',i,1); m=scan('i o i o',i,' ');
   r1=findc('xaybzc',c,m); r2=countc('aabbbc',c,m); w=scan('1a2b3c4',1,c,m);
   put 'P5 ' i= c= m= r1= r2= w=;
 end;
run;
data _null_; set t;
 where findc('xaybzcC',c,'o')=2;
 put 'P6 ' c=;
run;
data _null_; set t;
 if findc('xaybzcC',c,'o')=2;
 put 'P7 ' c=;
run;
