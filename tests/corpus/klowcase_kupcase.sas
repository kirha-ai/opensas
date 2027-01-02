/* FEAT-klowcase (GH#141): KLOWCASE and KUPCASE. In a UTF-8 session (D-038)
   they are LOWCASE and UPCASE under another name: on SAS 9.4 M9 this program
   prints the same lines when every K name is replaced by the plain one, and
   the last step finds no code point where the two differ. Every expected
   line is the output of this program on SAS 9.4 M9 (UTF-8 session, Linux).
   Text is written as hex and printed with $HEX so the fixture is ASCII. */
data _null_;
  length r $20 a2 $2 a3 $3 a4 $4 a5 $5 a6 $6;
  /* the ticket's three lines */
  r = klowcase("ABC");                    put 't1  ' r;
  r = klowcase('C389434F4C4520C39C4E'x);  put 't2  ' r $hex20.;
  l = lengthc(klowcase("AB  "));          put 't3  ' l;
  l = lengthc(kupcase("ab  "));           put 't4  ' l;
  /* Latin-1, Latin Extended-A, Greek, Cyrillic */
  r = kupcase('C3A961'x);                 put 'u1  ' r $hex6.;
  r = kupcase('C481C5BE'x);               put 'u2  ' r $hex8.;
  r = kupcase('CEB1CF89'x);               put 'u3  ' r $hex8.;
  r = klowcase('D096D0AF'x);              put 'l3  ' r $hex8.;
  /* sharp s stays; y-diaeresis; micro sign becomes Greek capital mu */
  r = kupcase('C39FC3BFC2B5'x);           put 'u4  ' r $hex12.;
  /* capital sharp s lowers to sharp s, three bytes to two */
  r = klowcase('E1BA9E'x);                put 'l4  ' r $hex6.;
  r = klowcase('C5B8'x);                  put 'l5  ' r $hex4.;
  /* dotted capital I: lowercase is plain i; dotless i: uppercase is plain I */
  r = klowcase('C4B041'x);                put 'l6  ' r $hex6.;
  r = kupcase('C4B161'x);                 put 'u5  ' r $hex6.;
  /* no final sigma */
  r = klowcase('CE91CEA320CE91CEA3CE91'x); put 'l7  ' r $hex22.;
  r = kupcase('CEB1CF82'x);               put 'u6  ' r $hex8.;
  /* a mapping that grows by a byte (C990 -> E2B1AF, C8BA -> E2B1A5): the
     result has the length of the argument, a literal ... */
  l = lengthc(kupcase('C990'x));          put 'c1  ' l;
  r = kupcase('C990'x);                   put 'c2  ' r $hex8.;
  r = kupcase('C990C990'x);               put 'c3  ' r $hex8.;
  r = kupcase('C3A9C990'x);               put 'c4  ' r $hex8.;
  r = kupcase('6162C990'x);               put 'c5  ' r $hex8.;
  r = klowcase('4142C8BA'x);              put 'c6  ' r $hex8.;
  r = klowcase('C8BA'x);                  put 'c7  ' r $hex8.;
  l = lengthc(kupcase('C4B161'x));        put 'c8  ' l;
  /* ... or a declared variable, whose trailing blanks are room */
  a2 = 'C990'x;       r = kupcase(a2);    put 'g1  ' r $hex8.;
  a3 = 'C990'x;       r = kupcase(a3);    put 'g2  ' r $hex8.;
  a4 = 'C990C990'x;   r = kupcase(a4);    put 'g3  ' r $hex8.;
  a4 = 'C3A9C990'x;   r = kupcase(a4);    put 'g4  ' r $hex8.;
  a4 = '6162C990'x;   r = kupcase(a4);    put 'g5  ' r $hex8.;
  a5 = '61C99062'x;   r = kupcase(a5);    put 'g6  ' r $hex10.;
  a4 = '4142C8BA'x;   r = klowcase(a4);   put 'g7  ' r $hex8.;
  a4 = '41C8BA42'x;   r = klowcase(a4);   put 'g8  ' r $hex8.;
  a6 = 'C990C990'x;   r = kupcase(a6);    put 'g9  ' r $hex12.;
  a6 = 'C4B1C4B1C4B1'x; r = kupcase(a6);  put 'g10 ' r $hex12.;
  a5 = 'ab';          l = lengthc(kupcase(trim(a5))); put 'g11 ' l;
run;
/* assignment without LENGTH: the new variable has the length of the argument */
data _null_;
  length a3 $3 a7 $7;
  a3 = 'abc'; a7 = 'C990'x;
  n1 = kupcase(a3); n2 = klowcase(a7); n3 = kupcase("ab"); n4 = kupcase(a3 || a7);
  v1 = vlength(n1); v2 = vlength(n2); v3 = vlength(n3); v4 = vlength(n4);
  put 'v1  ' v1 v2 v3 v4;
  n5 = kupcase(a7); put 'v2  ' n5 $hex14.;
run;
/* a blank argument */
data _null_;
  length r $20 c $5;
  c = ' ';
  r = kupcase(c);    put 'm1  ' r $hex6.;
  r = klowcase(' '); l = lengthc(klowcase(' ')); put 'm2  ' r $hex6. l;
  put 'm3  ' _error_;
run;
/* %SYSFUNC */
%let s=%sysfunc(inputc(C3A961,$hex6.));
%let t=%sysfunc(inputc(C38941,$hex6.));
%let g=%sysfunc(inputc(C990,$hex4.));
%let s1=%sysfunc(kupcase(&s));
%let s2=%sysfunc(klowcase(&t));
%let s6=%sysfunc(kupcase(&g));
%let s7=%sysfunc(kupcase(a&g.b&g));
%put s3=%sysfunc(kupcase(abc def)) s4=%sysfunc(klowcase(ABC DEF)) s5=[%sysfunc(kupcase(%str(  ab  )))];
data _null_;
  length r $8;
  r = "&s1"; put 's1  ' r $hex6.;
  r = "&s2"; put 's2  ' r $hex6.;
  r = "&s6"; put 's6  ' r $hex6.;
  r = "&s7"; put 's7  ' r $hex12.;
run;
/* a WHERE that folds case finds both spellings */
data in; length c $6; c = 'C3A961'x; output; c = 'C38941'x; output; c = 'C3A962'x; output; run;
data _null_; set in; where klowcase(c) = 'C3A961'x; put 'w1  ' c $hex6.; run;
/* PROC SQL: the column has the length of the argument */
proc sql; create table o as select kupcase(c) as k, klowcase('AB') as l from in; quit;
data _null_; set o(obs=1); lk = vlength(k); ll = vlength(l); put 'q1  ' k $hex6. +1 lk ll; run;
/* K against plain, over the blocks that hold every code point SAS changes
   (as in session_utf8_case_table.sas; a scan of all of U+0080..U+10FFFF on
   SAS gives the same four numbers) */
data _null_;
  length s u l ku kl $8;
  nu = 0; nl = 0; du = 0; dl = 0;
  do cp = 128 to 11775, 42560 to 44031, 65280 to 71935, 125184 to 125439;
    if cp < 2048 then s = byte(192 + int(cp / 64)) || byte(128 + mod(cp, 64));
    else if cp < 65536 then s = byte(224 + int(cp / 4096)) || byte(128 + mod(int(cp / 64), 64)) || byte(128 + mod(cp, 64));
    else s = byte(240 + int(cp / 262144)) || byte(128 + mod(int(cp / 4096), 64)) || byte(128 + mod(int(cp / 64), 64)) || byte(128 + mod(cp, 64));
    u = upcase(s); l = lowcase(s); ku = kupcase(s); kl = klowcase(s);
    if ku ne s then nu + 1;
    if kl ne s then nl + 1;
    if ku ne u then du + 1;
    if kl ne l then dl + 1;
  end;
  put 'scan ' nu= nl= du= dl=;
run;
