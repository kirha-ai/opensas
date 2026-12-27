/* GAP-searchpadmore: INDEXC/FINDC/COUNT/COUNTC and CAT read a bare character variable at
   its full declared width (and a computed one at its inferred length), like INDEX/FIND:
   count(w," ") on $10 "abcd" is 6, countc(w,"cd ") is 8, cat(w,"|") is 11 bytes.
   Expected lines measured on SAS 9.4 (SAS Studio). */
data _null_;
 length w $10 n $4 t $3;
 w='abcd'; n='d '; t='cd ';
 a1=indexc(w,' '); a2=indexc(w,'d '); a3=indexc(w,n); a4=indexc(w,t);
 put 'P1 ' a1= a2= a3= a4=;
 b1=findc(w,' '); b2=findc(w,'d '); b3=findc(w,n); b4=findc(w,' ','b'); b5=findc(w,'xz ');
 put 'P2 ' b1= b2= b3= b4= b5=;
 c1=count(w,' '); c2=count(w,'d '); c3=count(w,n); c4=count(w,'cd'); c5=count(w,'d ','t'); c6=count(w,' ','t');
 put 'P3 ' c1= c2= c3= c4= c5= c6=;
 d1=countc(w,' '); d2=countc(w,'cd '); d3=countc(w,n); d4=countc(w,'cd'); d5=countc(w,' ','t'); d6=countc(w,'d','v');
 put 'P4 ' d1= d2= d3= d4= d5= d6=;
 x=substr(w,1,5); 
 e1=index(x,'e '); e2=indexc(x,' '); e3=count(x,' '); e4=countc(x,' '); e5=findc(x,' '); e6=length(x);
 put 'P5 ' e1= e2= e3= e4= e5= e6=;
 y=trim(w); 
 g1=index(y,'d '); g2=indexc(y,' '); g3=count(y,' '); g4=length(y); g5=lengthc(y);
 put 'P6 ' g1= g2= g3= g4= g5=;
 z=upcase(w);
 h1=index(z,'D '); h2=count(z,' '); h3=length(z); h4=lengthc(z);
 put 'P7 ' h1= h2= h3= h4=;
 u=scan('ab cd',2);
 i1=count(u,' '); i2=lengthc(u);
 put 'P8 ' i1= i2=;
 k1=cat(w,'|'); k2=cats(w,'|'); k3=catt(w,'|'); k4=catx('-',w,'x'); k5=cat(x,'|'); k6=cat(n,'|');
 put 'P9 ' k1= k2= k3= k4= k5= k6=;
 l1=length(k1); l2=lengthc(k1); l3=length(k5); l4=length(k6);
 put 'P10 ' l1= l2= l3= l4=;
 o1=w||'|'; o2=length(o1); o3=lengthc(o1);
 put 'P11 ' o1= o2= o3=;
run;
data d; length w $8 v $3; w='ab'; v='x'; n=5; output; w=''; v=''; output; run;
data _null_; set d;
 array a{2} $ w v;
 k1=cat(w,'|',v,'|',n); k2=cat(a{1},'-',a{2}); k3=cat(of a{*}); k4=cat('a ',w); 
 c1=count(w,' '); c2=countc(v,' '); c3=indexc(w,' '); c4=findc(w,' '); c5=countc(w,'a','v');
 put 'Q1 ' k1= k2= k3= k4=;
 put 'Q2 ' c1= c2= c3= c4= c5=;
 l1=length(k1); put 'Q3 ' l1=;
run;
