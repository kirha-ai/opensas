/* BUG-searchblanks: INDEX/FIND/FINDW/VERIFY see variable padding; literals
   keep their own width; FINDW words may hold delimiters; TRANSTRN with a
   zero-length target is invalid. Expected values are real SAS 9.4 results. */
data r;
  length w $10 s $6 t $4 u $8 x $20;
  w='abcd'; s='cat'; t='t'; u='abcd';
  a1=index("cat","t ");
  a2=index("cat ","t ");
  a3=index(s,"t ");
  a4=index(s,t);
  a5=index('xtx',t);
  c1=find(w,"d ");
  c2=find("abcd","d ");
  d1=verify(w,'abc');
  d2=verify(w,u);
  d3=verify('abc','abc');
  b1=findw("ab cd","ab cd");
  b2=findw("ab cd ef","ab cd");
  b3=findw("ab cd","ab cd ");
  b4=findw('ab cd ef','cd e');
  b5=findw('ab cd ef','cd ef',' ','e');
  b6=findw('ab cd ab cd','ab cd',5);
  b7=findw(w,"abcd ");
  x=transtrn(s," ","_");
  y=transtrn(s,trimn(""),"_");
run;
proc print data=r noobs; var a1-a5 c1 c2 d1-d3 b1-b7; run;
proc print data=r noobs; var x y; run;
