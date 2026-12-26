/* GAP-missingmore: PROC FORMAT INVALUE informats. Every value below is the
   result of real SAS 9.4 M9 (SAS Studio) for the same program:
   - a quoted key maps the field to a number / missing / special missing, a
     'a'-'c' range compares as text, a numeric range compares the field read
     as a number, OTHER catches the rest; with no OTHER a field that matches
     nothing is read as under _SAME_ (a standard numeric read; text that is
     no number is invalid data: missing, a NOTE, _ERROR_=1);
   - _ERROR_ is invalid data (a blank field too), and ?? silences it;
   - a width-less reference reads the informat's DEFAULT width: the longest
     key, 12 when a key is numeric, for a $ informat the longest key or
     result; (DEFAULT=) sets it;
   - (UPCASE) uppercases the field, never the keys (a lowercase key cannot
     match); (JUST) left-aligns it; _SAME_ of a $ informat keeps the field
     as written;
   - INPUT / INPUTN / INPUTC, list input with the colon modifier (the whole
     token is looked up), formatted input, the INFORMAT statement and SQL.
   SAS prints "Invalid data for d in line N c1-c2." and the record for the
   INPUT statement; opensas prints its house invalid-data NOTE (D-037: PUT
   and NOTEs are in the .log). */
proc format;
  invalue iv 'a'=1 'b'=2 other=.;
  invalue r 0-10=1 11-high=2;
  invalue s 'x'=99 other=_same_;
  invalue er 'ok'=1 other=_error_;
  invalue up (upcase) 'YES'=1 'NO'=0;
  invalue lu (upcase) 'yes'=1 'NO'=0 other=9;
  invalue just (just) 'a'=1;
  invalue ju (just upcase) 'A'=1 other=7;
  invalue $c 'a'='alpha' 'b'='beta' other='zz';
  invalue $cs 'a'='alpha' other=_same_;
  invalue $cn 'a'='alpha';
  invalue $kk 'abcdefg'='x';
  invalue $cu (upcase) 'A'='alpha' other=_same_;
  invalue $ce 'a'='alpha' other=_error_;
  invalue $nr 1-5='low' other='hi';
  invalue m 'na'=.A 'x'=._ 'neg'=-5 'r'=1.5 'long key'=8;
  invalue rr 'a'-'c'=1 'd'-<'f'=2 other=3;
  invalue lw low-<0=-1 0=0 0<-high=1;
  invalue nomatch 'a'=1;
  invalue mix 'N/A'=.N 0-100=_same_ other=_error_;
  invalue cm 'a','b'=1 'c'=2;
  invalue blank ' '=0 'a'=1;
  invalue ms .=0 .A=1 5=50 other=_same_;
  invalue dfl (default=4) 'a'=1 other=_same_;
  invalue sd 'x'=99 other=_same_;
  invalue dt 'start'='01JAN2020'd other=_same_;
  invalue ng 'a'=-1 'b'=+2 'c'=1e3;
  invalue fz (fuzz=0.5) 1=10 2=20;
  invalue ns (notsorted) 'b'=1 'a'=2;
run;
data _null_;
  x1=input('a',iv.); x2=input('b',iv.); x3=input('z',iv.); x4=input(' a',iv.); x5=input('A',iv.); x6=input('ab',iv.); x7=input('a  ',iv.); x8=input('',iv.);
  put (x1-x8) (=);
  r1=input('5',r.); r2=input('11',r.); r3=input('10.5',r.); r4=input('-1',r.); r5=input('abc',r.); r6=input('500',r.); r7=input('',r.); r8=input('1e1', r.); r9=input(' 7', r.); r10=input('5',r5.); r11=input('500',r5.);
  put (r1-r11) (=);
  put _error_=;
  s1=input('x',s.); s2=input('12',s.); s3=input('abc',s.); s4=input('1,234', s8.); s5=input('',s.); s6=input('12.5',s8.); s7=input('12',s8.); s8=input('1e2',s8.);
  put (s1-s8) (=);
  put _error_=;
  _error_=0;
  e1=input('ok',er.); put _error_=; e2=input('bad',er.); put _error_=;
  _error_=0;
  e3=input('bad', ?? er.); put e1= e2= e3= _error_=;
  e4=input('', er.); put e4= _error_=;
  _error_=0;
  u1=input('yes',up.); u2=input('No',up.); u3=input('NO',up.); u4=input('maybe',up.);
  put (u1-u4) (=);
  v1=input('yes',lu.); v2=input('YES',lu.); v3=input('no',lu.); v4=input('x',lu.);
  put (v1-v4) (=);
  _error_=0;
  j1=input('  a',just.); j2=input('  a', iv.); j3=input('  a',just3.); j4=input('  a', iv3.); j5=input(' a ',ju3.); j6=input('b',ju3.);
  put (j1-j6) (=);
  length c1-c8 $10 k1-k9 $12;
  c1=input('a',$c.); c2=input('q',$c.); c3=input('a',$cs.); c4=input('hello',$cs.); c5=input('hello',$cs10.); c6=input('a',$cn.); c7=input('q',$cn.); c8=input('qrs',$cn5.);
  put (c1-c8) (=);
  k1=input('abcdefg',$kk.); k2=input('abcdefgh',$kk.); k3=input('a',$c1.); k4=input('a',$cu.); k5=input('b',$cu.); k6=input('bcd',$cu3.);
  k7=input('a',$ce.); k8=input('q',$ce.); put _error_=; _error_=0; k9=input('q', ?? $ce.);
  put (k1-k9) (=) _error_=;
  length h1-h3 $8;
  h1=input('3',$nr.); h2=input('7',$nr.); h3=input('30',$nr2.);
  put h1= h2= h3=;
  n1=inputn('a','iv.'); n2=inputn('5','r.'); c9=inputc('a','$c.'); n3=inputn('a','iv');
  put n1= n2= c9= n3=;
  m1=input('na',m.); m2=input('x',m.); m3=input('neg',m.); m4=input('r',m.); m5=input('long key',m.); m6=input('long',m.); m7=input('NA',m.);
  put (m1-m7) (=);
  _error_=0;
  q1=input('a',rr.); q2=input('b',rr.); q3=input('c',rr.); q4=input('d',rr.); q5=input('f',rr.); q6=input('e',rr.); q7=input('cc',rr2.); q8=input('B',rr.);
  put (q1-q8) (=);
  l1=input('-5',lw5.); l2=input('0',lw5.); l3=input('3',lw5.); l4=input('.',lw5.); l5=input('abc',lw5.); l6=input('',lw5.); l7=input('-5',lw.); 
  put (l1-l7) (=);
  _error_=0;
  o1=input('a',nomatch.); o2=input('b',nomatch.); o3=input('12',nomatch.); o4=input('12',nomatch5.); o5=input('',nomatch.);
  put (o1-o5) (=) _error_=;
  _error_=0;
  y1=input('N/A',mix.); y2=input('50',mix.); y3=input('150',mix.); y4=input('5.5',mix.); y5=input('abc',mix.); y6=input('n/a',mix.);
  put (y1-y6) (=) _error_=;
  _error_=0;
  z1=input('a',cm.); z2=input('b',cm.); z3=input('c',cm.);
  b1=input(' ',blank.); b2=input('a',blank.); b3=input('',blank.);
  put (z1-z3) (=) (b1-b3) (=);
  w1=input('abc', iv1.); w2=input('b', iv10.); w3=input('5', r.);
  put w1= w2= w3=;
  g1=input('.',ms.); g2=input('A',ms.); g3=input('5',ms.); g4=input('7',ms.); g5=input('',ms.); g6=input('.A',ms.); g7=input('5.0',ms.);
  put (g1-g7) (=) _error_=;
  _error_=0;
  d1=input('abcd',dfl.); d2=input('1234567',dfl.); d3=input('a',dfl.);
  put d1= d2= d3=;
  _error_=0;
  t1=input('1234',sd4.2); t2=input('12.5',sd4.2); t3=input('1234',sd.); t4=input('start',dt.); t5=input('5',dt.);
  p1=input('a',ng.); p2=input('b',ng.); p3=input('c',ng.);
  f1=input('1.3',fz.); f2=input('1.6',fz.); f3=input('1',fz.); a1=input('b',ns.);
  put t1= t2= t3= t4= t5= p1= p2= p3= f1= f2= f3= a1= _error_=;
run;
data t1;
  input a : iv. b : r. c : $c. d : s.;
  datalines;
a 5 a 12
b 11 q x
z 50 b abc
;
proc print data=t1; run;
proc contents data=t1; run;
data t2;
  input @1 a iv1. @3 b r2. @6 c $c1.;
  datalines;
a  5 a
b 11 q
;
proc print data=t2; run;
data t3;
  informat a iv. b r. c $c.;
  input a b c;
  datalines;
a 5 a
b 11 b
;
proc print data=t3; run;
proc contents data=t3; run;
data t4;
  input a : er. b;
  datalines;
ok 1
no 2
;
proc print data=t4; run;
data t5;
  input a iv. +1 b $c. +1 c;
  datalines;
a b 7
b q 8
;
proc print data=t5; run;
data t6;
  length w $3;
  input w : $c. v : $c. u : $kk.;
  datalines;
a b abcdefgh
q abcdefgh abcdefg
;
proc print data=t6; run;
proc contents data=t6; run;
data t7; x='a'; y='5'; run;
proc sql; select input(x, iv.) as ix, input(x,$c.) as cx from t7; quit;
