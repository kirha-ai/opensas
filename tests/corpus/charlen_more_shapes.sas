/* GAP-charlenunknown: lengths of PUT without a width (Z, F, HEX, BINARY,
   ROMAN, WORDS, NLNUM, NLMNY, DTMONYY and others), of PROC SQL calls on
   constants, of scalar subqueries over a join, an inline view or a set
   operator, and of an element of a `_character_` array. The output checks
   the descriptor and comparison results (V: name, type, length; S: &SYSINFO
   of PROC COMPARE of the table against itself, 0 = every character length is
   recorded; X: values). Every V, S and X line is as SAS 9.4 M9 writes it. */
options nodate nonumber nocenter ls=200;
%macro chk(ds);
proc contents data=&ds out=_c noprint; run;
proc sort data=_c; by varnum; run;
data _null_; set _c; length line $200;
  line=catx(' ', "V &ds", name, type, length); put line;
run;
proc compare base=&ds compare=&ds noprint; run;
data _null_; put "S &ds self=&sysinfo"; run;
%mend;
data a; length grp $6 sub $3 long $40; x=1.5; grp='alpha'; sub='a'; long='z'; output;
  x=5; grp='beta'; sub='b'; long='yy'; output; run;
data b; length k $11 sub $3 grp $9; k='kkk'; sub='a'; grp='g'; output;
  k='zz'; sub='b'; grp='h'; output; run;
/* PUT without a width: DATA step and PROC SQL give the same lengths */
data p(drop=grp sub long); set a;
  z=put(x,z.); f=put(x,f.); h=put(x,hex.); bi=put(x,binary.); r=put(x,roman.); w=put(x,words.);
  wf=put(x,wordf.); nn=put(x,nlnum.); nm=put(x,nlmny.); dm=put(x,dtmonyy.); o=put(x,octal.);
  s=put(x,ssn.); nx=put(x,numx.); wx=put(x,weekdatx.); wd=put(x,worddatx.); nd=put(x,nldate.);
  ni=put(x,nlmnyi.); pn=put(x,percentn.);
run;
%chk(p)
proc sql; create table q as select x,
  put(x,z.) as z, put(x,f.) as f, put(x,hex.) as h, put(x,binary.) as bi, put(x,roman.) as r,
  put(x,words.) as w, put(x,wordf.) as wf, put(x,nlnum.) as nn, put(x,nlmny.) as nm,
  put(x,dtmonyy.) as dm, put(x,octal.) as o, put(x,ssn.) as s, put(x,numx.) as nx,
  put(x,weekdatx.) as wx, put(x,worddatx.) as wd, put(x,nldate.) as nd, put(x,nlmnyi.) as ni,
  put(x,percentn.) as pn, cats(put(x,z.)) as cz
  from a; quit;
%chk(q)
/* the values behind those lengths */
data _null_; length w1 w2 $20 r1 r2 $16;
  do x=5, 9.5, 12, -1, 3999, 9999, 10000, -10000, 999999999, 1e9, -1e9, 1e20, -1e20, .;
    z=put(x,z.); f=put(x,f.); h=put(x,hex.); bi=put(x,binary.); r=put(x,roman.); w=put(x,words.);
    wf=put(x,wordf.); nn=put(x,nlnum.); nm=put(x,nlmny.); dm=put(x,dtmonyy.); o=put(x,octal.);
    put 'X ' x best12. '|' z $char1. '|' f $char1. '|' h $char8. '|' bi $char8. '|' r $char6. '|'
      w $char10. '|' wf $char10. '|' nn $char6. '|' nm $char9. '|' dm $char5. '|' o $char3. '|';
  end;
  w1=put(1e9,words20.); w2=put(-1e9,words20.); r1=put(9999,roman16.); r2=put(10000,roman16.);
  put 'X ' w1= w2= r1= r2=;
  h1=put(9.3e18,hex8.); h2=put(-9.3e18,hex8.); o1=put(-1e20,octal6.); b1=put(-1e20,binary8.);
  put 'X ' h1= h2= o1= b1=;
run;
/* PROC SQL: a call on constants is as long as its value when SAS evaluates it
   at compile time, else it has the run-time length of its function */
proc sql; create table c as select
  char('abc',2) as c1, first('abc') as c2, dequote('"ab"') as c3, translate('abc','x','a') as c4,
  choosec(1,'a','bb') as c5, soundex('abcdef') as c6, md5('a') as c7, sha256('a') as c8,
  prxchange('s/a/b/',1,'abc') as c9, transtrn('abc','a','xx') as c10, catq('a','b','c') as c11,
  propcase('ab cd') as c12, reverse('abc ') as c13, left('  ab') as c14, right('ab  ') as c15,
  repeat('ab',2) as c16, coalescec('','ab') as c17, symget('sysday') as c18,
  strip(put(5,8.2)) as c19, cats(put(5,z3.)) as c20, strip(put('ab',$5.)) as c21,
  cats(put(today(),date9.)) as c22, strip(put(1+1,8.)) as c23, cats(input('ab',$5.)) as c24,
  putn(5,'z3.') as c25, substr('abcdef',length('ab')) as c26, scan('a b c',max(1,2)) as c27,
  strip(upcase(' ab ')) as c28, left(trim('  ab  ')) as c29, cats(upcase('a'),lowcase('B')) as c30,
  ifc(length('a')=1,'yes','no') as c31, ifc(length('a'),'yes','no') as c32,
  ifc(1+1=2,'yes','no') as c33, cats(length('abc')+1) as c34, cats((length('a'))) as c35,
  cats(1=1 and 2=2) as c36, substr('abcdef',length('ab')+1) as c37, cats(-1) as c38,
  cats(-abs(1)) as c39, cats(1/3) as c40, cats(year('01jan2020'd)) as c41,
  repeat('a',198) as c42, repeat('a',250) as c43, strip(repeat('a',250)) as c44,
  cats(repeat('a',250))||'x' as c45, upcase(repeat('a',250)) as c46,
  urlencode('a b') as c47, htmlencode('a<b') as c48, collate(65,70) as c49,
  stname('NC') as c50, cats(soundex('abc')) as c51, strip(tranwrd('abc','a','xx')) as c52,
  upcase(coalesce('a','bbb')) as c53, repeat(trimn('a'),2) as c54, compress(trimn('a b')) as c55,
  ifc(1,tranwrd('a','a','b'),'cc') as c56, cats('a',symget('sysday')) as c57,
  put(5,roman.) as c58, put(5,words.) as c59, strip(put(.,best.)) as c60
  from a; quit;
%chk(c)
/* the same functions on columns */
proc sql; create table d as select
  char(grp,2) as d1, first(grp) as d2, dequote(grp) as d3, subpad(grp,1,5) as d4,
  choosec(1,grp,long) as d5, nliteral(grp) as d6, md5(grp) as d7, catq('a',grp) as d8,
  repeat(grp,2) as d9, coalescec(grp,sub) as d10, putc(grp,'$5.') as d11, putn(x,'z3.') as d12,
  inputc(grp,'$5.') as d13, stname(sub) as d14, urlencode(grp) as d15, urldecode(grp) as d16,
  htmlencode(grp) as d17, htmldecode(grp) as d18, byte(x+64) as d19, soundex(grp) as d20,
  sha256(grp) as d21, prxchange('s/a/b/',1,grp) as d22, transtrn(grp,'a','b') as d23,
  input(grp,$3.) as d24, coalesce(grp,long) as d25, upcase(cats(grp)) as d26,
  put(cats(grp),$char.) as d27, left(put(x,best.)) as d28, soundex(grp)||'x' as d29,
  char(grp,1)||first(sub) as d30
  from a; quit;
%chk(d)
/* scalar subqueries over a join, an inline view, a set operator, RENAME= */
proc sql;
create view va as select grp, sub||'x' as sx, long from a;
create table j as select
  (select max(a.grp) from a, b where a.sub=b.sub) as j1,
  (select max(b.k) from a inner join b on a.sub=b.sub) as j2,
  (select max(t2.grp) from a as t1, b as t2 where t1.sub=t2.sub) as j3,
  (select max(t1.grp||t2.k) from a t1 cross join b t2) as j4,
  (select max(b.k) from a right join b on a.sub=b.sub) as j5,
  (select max(upcase(t2.k)) from a t1, b t2) as j6,
  (select max(case when t1.x>1 then t1.grp else t2.k end) from a t1, b t2) as j7,
  (select max(grp) from (select grp from a)) as v1,
  (select max(g2) from (select grp||'x' as g2 from a)) as v2,
  (select max(g) from (select max(long) as g from a)) as v3,
  (select max(g) from (select upcase(sub) as g from a union select k from b)) as v4,
  (select max(sx) from va) as v5,
  (select max(g) from (select cats(grp) as g from a)) as v6,
  (select max(g) from (select grp as g length=20 from a)) as v7,
  (select max(g) from (select case when x>1 then grp else long end as g from a)) as v8,
  (select max(grp) from a union select max(grp) from a) as u1,
  (select max(sub) from a intersect select max(sub) from b) as u2,
  (select max(sub) from a except select max(k) from b) as u3,
  (select max(k) from b except select max(sub) from a) as u4,
  (select max(long) from a intersect select max(long) from a) as u5,
  (select max(k) length=20 from b) as o1,
  (select max(k) from b(rename=(k=kk grp=k))) as o2
  from a; quit;
%chk(j)
data _null_; set j(obs=1); put 'X ' j4= v2= v4= u3= u4= o2=; run;
/* an element of a special-list array is as long as its longest member */
data r1(keep=y1-y4); length a $3 b $12 c $5; n=1; array ch{*} _character_; a='x'; b='y'; c='z';
  i=2; y1=ch{i}; y2=ch{1}; y3=upcase(ch{i}); y4=ch{i}||'x'; run;
%chk(r1)
data r2(keep=y1 y2); set a; array ch{*} _character_; i=1; y1=ch{i}; d='lateone89'; y2=ch{2}; run;
%chk(r2)
data r3(keep=y1); length a $3; array ch{*} _character_; b='twelve chars'; i=1; y1=ch{i}; run;
%chk(r3)
data r4(keep=y1); length a $3 b $7; array al{*} _all_; i=1; y1=al{i}; run;
%chk(r4)
data r5(keep=y1 y2); length a1 $3 a2 $7 a3 $4 q $30; array r{*} a1-a3; array d{*} a1--a3;
  i=1; y1=r{i}; y2=d{i}; run;
%chk(r5)
data r6(keep=y1); a='abc'; b=put(1,z5.); c=a||b; array ch{*} _character_; i=1; y1=ch{i}; run;
%chk(r6)
data r7(keep=y0-y2); set a; length y0 $2; array ch{*} _character_; i=1; y1=ch{i};
  array c2{*} $ _character_; y2=c2{i}; run;
%chk(r7)
