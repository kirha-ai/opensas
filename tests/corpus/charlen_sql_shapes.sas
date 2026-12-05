/* GAP-charlenunknown: lengths of PROC SQL character columns from calls on
   constants, PUT without a width, nested CASE and scalar subqueries. Every
   V and S line is what SAS 9.4 M9 writes for this program (V: name, type,
   length; S: &SYSINFO of PROC COMPARE of the table against itself, 0 = every
   character length is recorded). */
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
proc format;
  value $sx 'a'='Alpha one' 'b'='B';
  value nf 1='one' 2='twelve chars' other='o';
  value emp 1=' ';
  value lead 1='   x   ';
  value mix 1='ab' 2=[date11.];
  value rg 1-5='low' 6-high='higher';
run;
data a; length grp $6 sub $3 long $40; x=1.5; grp='alpha'; sub='a'; long='z'; output;
  x=5; grp='beta'; sub='b'; long='yy'; output; run;
data b; length k $11 sub $3; k='kkk'; sub='a'; run;
/* calls on constants are folded */
proc sql; create table c1 as select
  cats('CARDIAC',' DISORDERS') as c1, cat('a ','b ') as c2, catx('-','a','b') as c3,
  upcase('abc') as c4, trim('ab  ') as c5, strip(' a ') as c6, substr('abcdef',2,3) as c7,
  put(5,8.2) as c8, left('  ab') as c9, compress('a b c') as c10, 'a'||'b ' as c11,
  byte(65) as c12, ifc(1,'a','bb') as c13, coalesce('a','bbb') as c14, quote('a') as c15,
  reverse('ab ') as c16, scan('abc de',2) as c17, tranwrd('abc','a','xx') as c18,
  repeat('a',2) as c19, lowcase('AB'||'C') as c20, cats(x,'a') as c21,
  trim('ab')||grp as c22, cats('a',cats('b','c')) as c23, compbl('a    b') as c24,
  substr('abcdef',1+1) as c25, ifc(x>0,'a','bb') as c26, trim(left('  a ')) as c27,
  scan('abc de',5) as c28, substr('ab    ',1,5) as c29, repeat('ab ',1) as c30,
  quote('a  ') as c31, ''||'a' as c32, ' '||'a' as c33, ''||grp as c34, '' as c35,
  substrn('abcdef',2,3) as c36, trimn('ab  ') as c37, cats(substrn('abc',1,2)) as c38,
  cats(coalesce('a','bbb')) as c39, trim(upcase('ab  ')) as c40, cats(1,2) as c41,
  substr(upcase('abcdef'),3) as c42, trim(' a '||'b ') as c43, compress('a b'||'c') as c44,
  cats('a'||'b ','c') as c45, substr(tranwrd('abc','a','x'),2) as c46, trim(('ab  ')) as c47,
  trim(case when 1 then 'a' else 'bbbb' end) as c48, cats('a',1+1) as c49,
  substr('abcdef',1,2)||'x' as c50, trim('a')||trim('b  ') as c51
  from a; quit;
%chk(c1)
/* PUT without a width takes the format's default width */
proc sql; create table p1 as select
  put(x,best.) as p1, put(x,date.) as p2, put(x,comma.) as p3, put(x,dollar.) as p4,
  put(x,percent.) as p5, put(x,time.) as p6, put(x,datetime.) as p7, put(x,mmddyy.) as p8,
  put(x,yymmdd.) as p9, put(x,e8601da.) as p10, put(x,worddate.) as p11,
  put(x,weekdate.) as p12, put(x,monyy.) as p13, put(x,yymmdds.) as p14,
  put(x,negparen.) as p15, put(x,julian.) as p16, put(x,year.) as p17, put(x,e.) as p18,
  put(x,d.) as p19, put(x,pvalue.) as p20, put(x,date9.) as p21,
  put(grp,$char.) as p22, put(grp,$upcase.) as p24, put(grp,$hex.) as p25,
  put(trim(grp),$char.) as p26, put('abcd',$char.) as p27, put(grp||sub,$char.) as p28,
  put(grp,$sx.) as p29, put(x,nf.) as p30, put(x,emp.) as p31, put(x,lead.) as p32,
  put(x,mix.) as p33, put(x,rg.) as p34, put('a',$sx.) as p35,
  put(x,best.)||grp as p36, strip(put(x,best.)) as p37
  from a; quit;
%chk(p1)
/* nested CASE */
proc sql; create table n1 as select
  case when x>3 then case when x>4 then grp else sub end else 'z' end as n1,
  case when x>3 then 'a' else case sub when 'a' then long else 'q' end end as n2,
  (case when x>3 then grp else sub end)||'x' as n3,
  upcase(case when x>3 then grp else sub end) as n4,
  case when x>3 then upcase(case when x>4 then sub else 'ab' end) else 'z' end as n5,
  case when case when x>3 then 'a' else 'longcond' end ='a' then 'yy' else 'n' end as n6,
  coalesce(case when x>3 then grp end, sub) as n7,
  trim(case when x>3 then grp else long end) as n8,
  catx('-', case when x>3 then 'a' else 'b' end, 'c') as n9,
  case when 1 then case when 0 then 'aaaaaaa' else 'b' end else 'cc' end as n10,
  case sub when 'a' then case grp when 'alpha' then 'one' else 'two2' end when 'b' then 'x' end as n11,
  case when x>0 then cats('a','b') else 'c' end as n12
  from a; quit;
%chk(n1)
/* scalar subqueries */
proc sql; create table s1 as select
  (select max(grp) from a) as s1, (select long from a(obs=1)) as s2,
  (select 'abc' from a(obs=1)) as s3, (select upcase(sub) from a(obs=1)) as s4,
  (select distinct k from b) as s5, (select max(k) from b)||'x' as s6,
  coalesce((select max(k) from b),sub) as s7,
  case when x>3 then (select max(k) from b) else sub end as s8,
  upcase((select max(sub) from b)) as s9, (select trim(k) from b) as s10,
  (select case when 1 then k else 'a' end from b) as s11,
  (select (select max(long) from a) from b) as s12, (select max(trim(k)) from b) as s13,
  (select put(x,best.) from a(obs=1)) as s14, (select min(k) from b) as s15,
  trim((select max(k) from b)) as s16, (select cats('a','b') from b) as s17,
  (select cats(k) from b) as s18
  from a; quit;
%chk(s1)
