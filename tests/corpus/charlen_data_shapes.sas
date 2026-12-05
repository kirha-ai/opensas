/* GAP-charlenunknown: DATA step lengths of PUT without a width and of a copy
   of an array element. Every V, S and Z line is what SAS 9.4 M9 writes for
   this program (V: name, type, length; S: &SYSINFO of PROC COMPARE of the
   data set against itself, 0 = every character length is recorded). */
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
  value mix 1='ab' 2=[date11.];
run;
data p; length grp $6 sub $3; grp='alpha'; sub='a'; x=1.5;
  p1=put(x,best.); p2=put(x,date.); p3=put(x,comma.); p4=put(x,dollar.); p5=put(x,percent.);
  p6=put(x,time.); p7=put(x,datetime.); p8=put(x,mmddyy.); p9=put(x,yymmdd.);
  p10=put(x,e8601da.); p11=put(x,worddate.); p12=put(x,weekdate.); p13=put(x,monyy.);
  p14=put(x,yymmdds.); p15=put(x,negparen.); p16=put(x,julian.); p17=put(x,year.);
  p18=put(x,e.); p19=put(x,d.); p20=put(x,pvalue.); p21=put(x,qtr.); p22=put(x,month.);
  p23=put(grp,$char.); p24=put(grp,$upcase.); p25=put(grp,$hex.); p26=put(grp,$quote.);
  p27=put(sub,$quote.); p28=put('abcd',$char.); p29=put(trim(grp),$char.);
  p30=put(sub,$sx.); p31=put(x,nf.); p32=put(x,mix.); p33=strip(put(x,best.));
run;
%chk(p)
data t(keep=y1-y15);
  array t{3} $5 _temporary_; array u{3} $ _temporary_; array v{2} $ _temporary_ ('abcdefghijk','b');
  array w{3} $3 _temporary_ ('abcdefg','b','c'); array m{2,2} $7 _temporary_;
  length a1 $3 a2 $12 a3 $5; array a{3} $ a1 a2 a3; array c{3} $6;
  retain i 2; t{1}='hello'; t{2}='ab'; u{1}='abcdefghijkl'; a1='xx'; a2='yyyyyyyyyyyy';
  y1=t{i}; y2=t{1}; y3=u{i}; y4=v{i}; y5=w{1}; y6=m{1,2}; y7=a{i}; y8=a{1}; y9=c{i};
  y10=upcase(t{i}); y11=t{i}||'x'; y12=a{i}||a{1}; y13=(t[i]); y14=t{1};
  y14='abcdefghijklmnop'; z=vlength(y14); put y14= z=; y15='ab'; y15=t{1};
run;
%chk(t)
