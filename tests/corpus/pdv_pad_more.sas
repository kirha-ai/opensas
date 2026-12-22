/* GAP-pdvpadmore: a character variable is its full blank-padded length for
   every function that keeps or sees trailing blanks, a computed variable has
   the length of its FIRST textual assignment (later stores truncate at it, a
   later literal never changes it), and array elements, RETAIN'd variables and
   variables read back from a data set behave the same.
   Every expected line was measured on SAS 9.4 (SAS Studio). */

/* 1. length given by the first (computed) assignment: vlength, lengthc, || */
data _null_;
 length w $10; w='abcd'; n=5; x=2;
 a1=choosec(1,'ab','cdef'); a2=trimn(w); a3=right(w); a4=soundex(w); a5=vname(w);
 a6=nliteral(w); a7=subpad(w,1,3); a8=catq('a',w); a9=md5('a'); a10=lag(w);
 a11=prxchange('s/a/b/',1,w); a12=transtrn(w,'a','b'); a13=putc(w,'$5.'); a14=urldecode(w);
 a15=putn(n,'z5.'); a16=htmlencode(w); a17=stname('NC'); a18=n||'x'; a19=x*2||'ab';
 a20=(x>1)||'a'; a21=ifc(1,w,w)||choosec(1,w); a22=lag2(w); a23=sha256(w); a24=kstrip(w);
 l=vlength(a1); c=lengthc(a1); k=length(a1||'|'); put 'A1 ' l= c= k=;
 l=vlength(a2); c=lengthc(a2); k=length(a2||'|'); put 'A2 ' l= c= k=;
 l=vlength(a3); c=lengthc(a3); k=length(a3||'|'); put 'A3 ' l= c= k=;
 l=vlength(a4); c=lengthc(a4); k=length(a4||'|'); put 'A4 ' l= c= k=;
 l=vlength(a5); c=lengthc(a5); k=length(a5||'|'); put 'A5 ' l= c= k=;
 l=vlength(a6); c=lengthc(a6); k=length(a6||'|'); put 'A6 ' l= c= k=;
 l=vlength(a7); c=lengthc(a7); k=length(a7||'|'); put 'A7 ' l= c= k=;
 l=vlength(a8); c=lengthc(a8); k=length(a8||'|'); put 'A8 ' l= c= k=;
 l=vlength(a9); c=lengthc(a9); k=length(a9||'|'); put 'A9 ' l= c= k=;
 l=vlength(a10); c=lengthc(a10); k=length(a10||'|'); put 'A10 ' l= c= k=;
 l=vlength(a11); c=lengthc(a11); k=length(a11||'|'); put 'A11 ' l= c= k=;
 l=vlength(a12); c=lengthc(a12); k=length(a12||'|'); put 'A12 ' l= c= k=;
 l=vlength(a13); c=lengthc(a13); k=length(a13||'|'); put 'A13 ' l= c= k=;
 l=vlength(a14); c=lengthc(a14); k=length(a14||'|'); put 'A14 ' l= c= k=;
 l=vlength(a15); c=lengthc(a15); k=length(a15||'|'); put 'A15 ' l= c= k=;
 l=vlength(a16); c=lengthc(a16); k=length(a16||'|'); put 'A16 ' l= c= k=;
 l=vlength(a17); c=lengthc(a17); k=length(a17||'|'); put 'A17 ' l= c= k=;
 l=vlength(a18); c=lengthc(a18); k=length(a18||'|'); put 'A18 ' l= c= k=;
 l=vlength(a19); c=lengthc(a19); k=length(a19||'|'); put 'A19 ' l= c= k=;
 l=vlength(a20); c=lengthc(a20); k=length(a20||'|'); put 'A20 ' l= c= k=;
 l=vlength(a21); c=lengthc(a21); k=length(a21||'|'); put 'A21 ' l= c= k=;
 l=vlength(a22); c=lengthc(a22); k=length(a22||'|'); put 'A22 ' l= c= k=;
 l=vlength(a23); c=lengthc(a23); k=length(a23||'|'); put 'A23 ' l= c= k=;
 l=vlength(a24); c=lengthc(a24); k=length(a24||'|'); put 'A24 ' l= c= k=;
run;

/* 2. functions read a variable (or an array element) at its full length */
data _null_;
 length w $10 c $12 v $100; w='abcd'; c='ab,cd'; n=5; i=2;
 array t{3} $5 ('a','bb','ccc');
 a=substr(w,1,3); retain lit 'pqrs  ';
 v=cat('[',upcase(w),']'); put 'P1 ' v=;
 v=cat('[',right(w),']'); put 'P2 ' v=;
 v=cat('[',reverse(w),']'); put 'P3 ' v=;
 v=cat('[',translate(w,'_',' '),']'); put 'P4 ' v=;
 v=cat('[',tranwrd(w,' ','_'),']'); put 'P5 ' v=;
 v=cat('[',tranwrd(w,'d ','x'),']'); put 'P6 ' v=;
 v=cat('[',compress(w,'a'),']'); put 'P7 ' v=;
 v=cat('[',compbl(w),']'); put 'P8 ' v=;
 v=cat('[',quote(w),']'); put 'P9 ' v=;
 v=cat('[',repeat(w,1),']'); put 'P10 ' v=;
 v=cat('[',scan(c,2,','),']'); put 'P11 ' v=;
 v=cat('[',propcase(w),']'); put 'P12 ' v=;
 v=cat('[',coalescec(w,'x'),']'); put 'P13 ' v=;
 v=cat('[',ifc(1,w,'x'),']'); put 'P14 ' v=;
 v=cat('[',choosec(1,w,'x'),']'); put 'P15 ' v=;
 v=cat('[',input(w,$char5.),']'); put 'P16 ' v=;
 v=cat('[',put(w,$char.),']'); put 'P17 ' v=;
 v=cat('[',put(w,$hex.),']'); put 'P18 ' v=;
 v=cat('[',urlencode(w),']'); put 'P19 ' v=;
 v=cat('[',catq('a',w),']'); put 'P20 ' v=;
 v=cat('[',put(md5(w),$hex32.),']'); put 'P21 ' v=;
 v=cat('[',put(md5('abcd'),$hex32.),']'); put 'P22 ' v=;
 v=cat('[',put(sha256(w),$hex16.),']'); put 'P23 ' v=;
 v=cat('[',hashing('md5',w),']'); put 'P25 ' v=;
 v=cat('[',upcase(t{2}),']'); put 'P26 ' v=;
 v=cat('[',left(t{i}),']'); put 'P27 ' v=;
 v=cat('[',t{i},']'); put 'P28 ' v=;
 v=cat('[',lowcase(upcase(left(w))),']'); put 'P29 ' v=;
 v=cat('[',substr(translate(w,'_',' '),3),']'); put 'P30 ' v=;
 v=cat('[',strip(translate(w,'_',' ')),']'); put 'P31 ' v=;
 v=cat('[',tranwrd(trim(w),' ','_'),']'); put 'P32 ' v=;
 v=cat('[',catx(',',w,upcase(w)),']'); put 'P33 ' v=;
 v=cat('[',upcase(a),']'); put 'P34 ' v=;
 v=cat('[',right(lit),']'); put 'P35 ' v=;
 v=cat('[',trim(w),'|',strip(w),'|',scan(w,1),'|',soundex(w),']'); put 'P36 ' v=;
 q1=notalpha(w); q2=notdigit(w); q3=anyspace(w); q4=notalnum(w); q5=anypunct(w); q6=notupper(upcase(w));
 q7=lengthm(w); q8=length(w); q9=notname(w); q10=notalpha(t{2}); q11=anyspace(t{i}); q12=notalpha(lit);
 put 'Q1 ' q1= q2= q3= q4= q5= q6= q7= q8= q9= q10= q11= q12=;
 q1=prxmatch('/d$/',upcase(w)); q2=length(right(w)); q3=verify(right(w),' '); q4=notalpha(trim(w));
 q5=lengthc(upcase(w)); q6=lengthc(substr(upcase(w),2,7)); q7=count(upcase(w),' '); q8=index(lowcase(w),'d ');
 q9=lengthc(lag(w)); q10=lengthc(tranwrd(w,'a','zz')); q11=compare(w,'abcd'); q12=whichc(w,'abcd');
 put 'Q2 ' q1= q2= q3= q4= q5= q6= q7= q8= q9= q10= q11= q12=;
 call symput('m1',w); call symputx('m2',w); call symput('m3',a); call symput('m4',upcase(w));
 call symput('m5',t{2}); call symput('m6',trim(w));
run;
%put R1 [&m1] [&m2] [&m3] [&m4] [&m5] [&m6];

/* 3. the FIRST textual assignment decides; later stores truncate, later
      literals do not shorten */
data _null_; length w $10; w='abcd'; x=2;
 if x>1 then b='abc'; else b='abcdef';
 if x>1 then c=substr(w,1,2); else c='xyzzyxyzzyxyzzy';
 if x<1 then e=upcase(w); else e=w||w;
 if x>1 then g=cats(w,'x'); else g='ab';
 select; when (x>1) h=trim(w); otherwise h='abcdefghijklmnopq'; end;
 do i=1 to 2; if i=1 then s4='x'; else s4=w||w; end;
 z1=''; z1=upcase(w);
 z3=upcase(w); z3='';
 z4=upcase(w); z4='abcdefghijklmnopqrstuvwxyz';
 z5=cats(w,'x'); z5='ab';
 z6=trim(w); z6=w||w||w;
 z7=put(x,3.); z7='abcdefgh';
 z8=scan(w,1); z8=repeat('ab',20);
 d=substr(w,1,2); d2=d; d3=d2||d; d='abcdefghijklmnopqrstuvwxyz';
 array vn{*} $ b c e g h s4 z1 z3 z4 z5 z6 z7 z8 d d2 d3;
 length nm $8 val $60;
 do i=1 to dim(vn); nm=vname(vn{i}); l=vlength(vn{i}); c2=lengthc(vn{i}); k=length(vn{i}||'|'); val=cat('[',trim(vn{i}),']'); put 'S' i +(-1) ' ' nm= l= c2= k= val=; end;
run;

/* 4. a bare RETAIN or a LABEL names the variable without giving it a length */
data src; length w $10; w='abcd'; output; w='q'; output; run;
data _null_; set src;
 retain keepme; retain lit 'ab'; label lb='x'; attrib at label='q';
 if _n_=1 then keepme=substr(w,1,3);
 if _n_=2 then late=upcase(w);
 lit=substr(w,1,3); lb=trim(w)||'x'; at=upcase(w);
 l1=lengthc(keepme); l2=lengthc(late); l3=length(late||'|'); l4=lengthc(lit); l5=length(keepme||'|');
 l6=lengthc(lb); l7=vlength(at); l8=index(late,' ');
 put 'G1 ' l1= l2= l3= l4= l5= l6= l7= l8= lit=;
run;

/* 5. written to a data set and read back */
data rt; length w $10; w='abcd'; n=5;
 a=substr(w,1,3); a='abcdefghijklmnopq'; b=upcase(w); b=''; c=cats(w,'x'); d=w||w; d='x'; e=w||'!'; f=n||'x'; output;
 w='q'; e=''; output;
run;
data _null_; set rt;
 l1=vlength(a); l2=vlength(b); l3=vlength(c); l4=vlength(d); l5=vlength(e); l6=vlength(f);
 c1=lengthc(a); c2=lengthc(b); c3=lengthc(c); c4=lengthc(d); c5=lengthc(e); c6=lengthc(f);
 k1=length(a||'|'); k5=length(e||'|'); i1=index(c,'x '); i2=index(e,'! ');
 put 'U1 ' l1= l2= l3= l4= l5= l6= c1= c2= c3= c4= c5= c6= k1= k5= i1= i2= a= b= d=;
run;
data rt2; set rt; a=a||'zzzzzzzzzzzzzzzz'; g=a||b; h=upcase(a); h=repeat('q',30); run;
data _null_; set rt2; if _n_=1;
 l1=vlength(a); l2=vlength(g); l3=vlength(h); c1=lengthc(g); c2=lengthc(h);
 put 'U2 ' l1= l2= l3= c1= c2= a= h=;
run;

/* 6. arrays of character variables, _TEMPORARY_ included */
data _null_; length w $10; w='abcd';
 array t{3} $5 ('a','bb','ccc'); array u{2} $ p q; array v{2} $12 _temporary_ ('ab','cd'); array m{*} $ w z;
 p='x'; z='zz'; i=2;
 x=t{2}; y=u{1}||'|'; y1=upcase(t{i}); y2=t{i}||v{i}; y4=left(v{i});
 l1=lengthc(t{2}); l2=length(t{2}||'|'); l3=index(t{2},'b '); l4=length(cat(t{1},'|')); l5=lengthc(u{1});
 l6=lengthc(v{1}); l7=length(v{i}||'|'); l8=lengthc(m{1}); l9=lengthc(m{2}); l10=lengthc(x); l11=lengthc(y);
 l12=count(t{i},' '); l13=length(m{i}||'|'); l14=lengthc(upcase(t{i})); l15=lengthc(t{i}||v{i});
 put 'F1 ' l1= l2= l3= l4= l5= l6= l7= l8= l9= l10= l11= l12= l13= l14= l15=;
 do i=1 to 3; zz=t{i}||'|'; put 'F2 ' zz=; end;
 i=2;
 l1=vlength(y1); l2=vlength(y2); l4=vlength(y4); l5=index(v{i},'d '); l6=verify(t{i},'b'); l7=countc(v{i},' ');
 put 'F3 ' l1= l2= l4= l5= l6= l7=;
 t{1}='abcdefgh'; v{1}='abcdefghijklmnopqrst'; l1=lengthc(t{1}); l2=lengthc(v{1}); put 'F4 ' l1= l2= t{1}=;
run;
