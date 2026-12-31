/* FEAT-sessionutf8 (GH#147, D-038): the session encoding is UTF-8, so the
   case functions change non-ASCII letters too. Every expected line is the
   output of this program on SAS 9.4 M9 (UTF-8 session, Linux). Text is
   written as hex and printed with $HEX so the fixture itself is ASCII. */
%put enc=&sysencoding;
%put &=sysencoding;
data _null_;
  length r $20 a2 $2 a3 $3 a4 $4 a5 $5;
  /* Latin-1, the ticket's three lines */
  r = upcase('C3A961'x);                 put 'u1  ' r $hex6.;
  r = lowcase('C38941'x);                put 'l1  ' r $hex6.;
  r = lowcase('C389434F4C4520C39C4E'x);  put 'l2  ' r $hex20.;
  /* Latin Extended-A, Greek, Cyrillic */
  r = upcase('C481C5BE'x);               put 'u2  ' r $hex8.;
  r = upcase('CEB1CF89'x);               put 'u3  ' r $hex8.;
  r = lowcase('D096D0AF'x);              put 'l3  ' r $hex8.;
  /* sharp s stays; y-diaeresis; micro sign becomes Greek capital mu */
  r = upcase('C39FC3BFC2B5'x);           put 'u4  ' r $hex12.;
  /* dotted capital I: lowercase is plain i; dotless i: uppercase is plain I */
  r = lowcase('C4B041'x);                put 'l4  ' r $hex6.;
  r = upcase('C4B161'x);                 put 'u5  ' r $hex6.;
  /* no final sigma */
  r = lowcase('CE91CEA320CE91CEA3CE91'x); put 'l5  ' r $hex22.;
  r = upcase('CEB1CF82'x);               put 'u6  ' r $hex8.;
  /* a mapping that grows by a byte (C990 -> E2B1AF, C8BA -> E2B1A5) */
  a2 = 'C990'x;       r = upcase(a2);    put 'g1  ' r $hex8.;
  a3 = 'C990'x;       r = upcase(a3);    put 'g2  ' r $hex8.;
  a4 = 'C990C990'x;   r = upcase(a4);    put 'g3  ' r $hex8.;
  a4 = 'C3A9C990'x;   r = upcase(a4);    put 'g4  ' r $hex8.;
  a4 = '6162C990'x;   r = upcase(a4);    put 'g5  ' r $hex8.;
  a5 = '61C99062'x;   r = upcase(a5);    put 'g6  ' r $hex10.;
  a4 = '4142C8BA'x;   r = lowcase(a4);   put 'g7  ' r $hex8.;
  a4 = '41C8BA42'x;   r = lowcase(a4);   put 'g8  ' r $hex8.;
  /* PROPCASE */
  r = propcase('C3A9636F6C4520C3BC4E20C389434F4C45'x); put 'p1  ' r $hex34.;
  r = propcase('CEB1CEA3CE91CEA3'x);     put 'p2  ' r $hex16.;
  r = propcase('C7862DC786C786'x);       put 'p3  ' r $hex14.;
  r = propcase('61C3A962C38963'x, 'C3A9'x); put 'p4  ' r $hex14.;
  r = propcase('C3A961C2A0C3A9C389'x, 'C2A0'x); put 'p5  ' r $hex18.;
  r = propcase('aXbxc', 'x');            put 'p6  ' r;
  r = propcase('aXbxc', 'X');            put 'p7  ' r;
  a4 = 'C990C990'x;   r = propcase(a4);  put 'p8  ' r $hex10.;
  /* $UPCASE format and informat */
  r = put('C3A961'x, $upcase6.);         put 'f1  ' r $hex12.;
  r = put('C3A9C3A9'x, $upcase3.);       put 'f2  ' r $hex6.;
  r = put('C990'x, $upcase3.);           put 'f3  ' r $hex6.;
  r = put('C990'x, $upcase2.);           put 'f4  ' r $hex4.;
  r = input('C3A961'x, $upcase6.);       put 'f5  ' r $hex6.;
run;
/* macro functions */
%let s=%sysfunc(inputc(C3A961,$hex6.));
%let t=%sysfunc(inputc(C38941,$hex6.));
%let g=%sysfunc(inputc(C990,$hex4.));
%let m1=%upcase(&s);
%let m2=%qupcase(&s);
%let m3=%sysfunc(upcase(&s));
%let m4=%lowcase(&t);
%let m5=%qlowcase(&t);
%let m6=%upcase(&g);
data _null_;
  length r $8;
  r = "&m1"; put 'm1  ' r $hex6.;
  r = "&m2"; put 'm2  ' r $hex6.;
  r = "&m3"; put 'm3  ' r $hex6.;
  r = "&m4"; put 'm4  ' r $hex6.;
  r = "&m5"; put 'm5  ' r $hex6.;
  r = "&m6"; put 'm6  ' r $hex4.;
run;
/* a WHERE that folds case finds both spellings */
data in; length c $6; c = 'C3A961'x; output; c = 'C38941'x; output; c = 'C3A962'x; output; run;
data _null_; set in; where upcase(c) = 'C38941'x; put 'w1  ' c $hex6.; run;
