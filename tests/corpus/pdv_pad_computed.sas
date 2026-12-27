/* BUG-pdvpadlen: a computed character variable is $8 (compiler-inferred from
   the substr source) and reads as 8 bytes, blank-padded. Expected values are
   real SAS 9.4 results. */
data r;
  length v $8;
  v='abcdefgh';
  a=substr(v,2,5);
  b=ksubstr(v,2,5);
  g=substr(v,3);
  x=substr(v,2,5)||'!';
  y=trim(substr(v,2,5));
  m=a;
  o=substr(a,1,7);
  c=a||'|';
  la=lengthc(a); lb=lengthc(b); lg=lengthc(g); lx=lengthc(x); ly=lengthc(y);
  lm=lengthc(m); lo=lengthc(o); lc=length(c);
  d=index(a,'f '); e=find(a,'f '); f=verify(a,'bcdef'); h=findw(a,'bcdef ');
run;
proc print data=r noobs; var la lb lg lx ly lm lo lc d e f h; run;
