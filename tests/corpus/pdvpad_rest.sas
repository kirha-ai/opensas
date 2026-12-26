/* GAP-pdvpadrest: what GAP-pdvpadmore left. SAS 9.4 (SAS Studio), with
   `length w $10; w='abcd'; n=5;`:
   - DEQUOTE returns a value that does not START with a quotation mark whole
     (lengthc 10 for w; dequote(' "ab"') keeps its quotes) and a quoted one up
     to the closing mark (dequote('"ab" cd') is `ab`);
   - VVALUE of an unformatted character variable is its full length;
   - INPUT with $w. / $CHARw. / $UPCASEw. returns w bytes;
   - a width-less $UPCASE. / $CHAR. / $QUOTE. in a FORMAT statement creates a $8
     variable, $HEX. a $1 one and $HEXw. a $(w/2) one;
   - a variable created by assigning a number is numeric, so SUBSTR / SCAN /
     STRIP / COMPRESS of it are $12 (SUBSTRN of a numeric variable $32767, of a
     numeric constant $8);
   - TRANWRD / TRANSTRN / TRANSLATE read a variable target, replacement or list
     at full length (with fr $3 = 'b', tranwrd('abc b',fr,'x') changes nothing);
   - PUT with a width-less $UPCASE. is the variable's length, with $QUOTE. two
     more; PUTC with either writes 8 columns.
   Every value below is the SAS 9.4 result. */
data _null_;
 length w $10 q $12 fr $3 to $3 s $40;
 format f $upcase. g $char. h $quote. k $hex.;
 w='abcd'; n=5; q='"ab"'; fr='b'; to='x';
 l1=lengthc(dequote(w)); l2=lengthc(vvalue(w)); l3=lengthc(input(w,$char12.)); l4=lengthc(dequote(q)); l5=lengthc(input(w,$char4.)); l6=lengthc(input(w,$12.)); l7=lengthc(input(w,$upcase12.)); l8=lengthc(vvalue(n)); l9=lengthc(vvaluex('w'));
 put 'A1 ' l1= l2= l3= l4= l5= l6= l7= l8= l9=;
 f=upcase(w); g=w; h=w; k='ab';
 v1=vlength(f); v2=vlength(g); v3=vlength(h); v4=vlength(k);
 put 'A2 ' v1= v2= v3= v4= f= g= h= k=;
 a=substr(n,1,2); b=scan(n,1); c=strip(n); d=left(n); e=trim(n); u=upcase(n); cc=cats(n); ct=cat(n); rv=reverse(n); cp=compress(n); tw=tranwrd(n,'5','6'); tl=translate(n,'6','5'); rp=repeat(n,1); qq=quote(n); sn=substrn(n,1,2); pn=put(n,3.); 
 va=vlength(a); vb=vlength(b); vc=vlength(c); vd=vlength(d); ve=vlength(e); vu=vlength(u); vcc=vlength(cc); vct=vlength(ct); vrv=vlength(rv); vcp=vlength(cp); vtw=vlength(tw); vtl=vlength(tl); vrp=vlength(rp); vqq=vlength(qq); vsn=vlength(sn); vpn=vlength(pn);
 put 'A3 ' va= vb= vc= vd= ve= vu= vcc= vct= vrv= vcp= vtw= vtl= vrp= vqq= vsn= vpn=;
 put 'A4 [' a $char12. '] [' b $char12. '] [' c $char12. '] [' d $char12. ']';
 s=cat('[',tranwrd('abc b',fr,to),']'); put 'A5 ' s=;
 s=cat('[',tranwrd('ab  c',fr,to),']'); put 'A5 ' s=;
 s=cat('[',tranwrd('abc',fr,'x'),']'); put 'A5 ' s=;
 s=cat('[',tranwrd('abc','b',to),']'); put 'A5 ' s=;
 s=cat('[',translate('abc',to,fr),']'); put 'A5 ' s=;
 s=cat('[',translate('ab c',to,fr),']'); put 'A5 ' s=;
 s=cat('[',translate('ab c','xy',fr),']'); put 'A5 ' s=;
 s=cat('[',transtrn('abc b',fr,to),']'); put 'A5 ' s=;
 s=cat('[',transtrn('abc b',fr,trimn(to)),']'); put 'A5 ' s=;
 s=cat('[',tranwrd(w,fr,to),']'); put 'A5 ' s=;
 l1=lengthc(tranwrd(w,'a','xyz')); l2=lengthc(translate(w,'x','a')); l3=lengthc(tranwrd('abc b',fr,to)); l4=lengthc(transtrn(w,'a',trimn('')));
 put 'A6 ' l1= l2= l3= l4=;
 s=cat('[',put(w,$10.),']'); put 'A7 ' s=;
 s=cat('[',put(w,$12.),']'); put 'A7 ' s=;
 s=cat('[',put(w,$upcase.),']'); put 'A7 ' s=;
 s=cat('[',put(w,$upcase12.),']'); put 'A7 ' s=;
 s=cat('[',put(w,$quote.),']'); put 'A7 ' s=;
 s=cat('[',put(w,$quote14.),']'); put 'A7 ' s=;
 s=cat('[',put(w,$3.),']'); put 'A7 ' s=;
 s=cat('[',put('abcd',$upcase.),']'); put 'A7 ' s=;
 s=cat('[',put('abcd',$8.),']'); put 'A7 ' s=;
run;
data _null_;
 length w $10 lead $10 s $80;
 format f1 $upcase12. f2 $char3. f3 $hex8. f4 $quote12.;
 w='abcd'; n=5; lead='  ab';
 m=n+1; k=.; j=-n; cmp=(n>1);
 a1=substr(m,1,2); a2=strip(k); a3=scan(j,1); a4=left(cmp); a5=substr(n*2,1,3); a6=strip(n>2); a7=substrn(m,1,2); a8=substrn(w,1,2); a9=substrn(3,1,1);
 v1=vlength(a1); v2=vlength(a2); v3=vlength(a3); v4=vlength(a4); v5=vlength(a5); v6=vlength(a6); v7=vlength(a7); v8=vlength(a8); v9=vlength(a9);
 put 'B1 ' v1= v2= v3= v4= v5= v6= v7= v8= v9=;
 f1='ab'; f2='abcdef'; f3='abcdef'; f4='ab';
 v1=vlength(f1); v2=vlength(f2); v3=vlength(f3); v4=vlength(f4);
 put 'B2 ' v1= v2= v3= v4= f1= f2= f3= f4=;
 l1=lengthc(dequote(lead)); l2=lengthc(dequote('  ab')); l3=lengthc(dequote('  ab  ')); l4=lengthc(dequote(' "ab"  ')); l5=lengthc(dequote('"ab" cd')); l6=lengthc(dequote('ab"c"'));
 put 'B3 ' l1= l2= l3= l4= l5= l6=;
 s=cat('[',dequote('  ab  '),']'); put 'B4 ' s=;
 s=cat('[',dequote(lead),']'); put 'B4 ' s=;
 s=cat('[',dequote('"ab" cd'),']'); put 'B4 ' s=;
 s=cat('[',dequote(' "ab"  '),']'); put 'B4 ' s=;
 length h $64;
 l1=lengthc(vvalue(f1)); l2=lengthc(vvalue(f2)); l3=lengthc(vvalue(f4)); l4=lengthc(vvalue(lead)); 
 put 'B6 ' l1= l2= l3= l4=;
 l1=lengthc(input(w,$3.)); l2=lengthc(input(w,$char20.)); l3=lengthc(input('ab',$char5.)); l4=lengthc(input(w,$quote12.)); l5=lengthc(input(w,$hex4.)); l6=lengthc(inputc(w,'$char12.')); l7=lengthc(inputc(w,'$char',12));
 put 'B7 ' l1= l2= l3= l4= l5= l6= l7=;
 l1=lengthc(put(w,$upcase.)); l2=lengthc(put(w,$quote.)); l3=lengthc(put(w,$hex.)); l4=lengthc(put(w,$char.)); l5=lengthc(put('ab',$quote.)); l6=lengthc(put('ab',$upcase.)); l7=lengthc(put(lead,$quote.)); l8=lengthc(putc(w,'$upcase.')); l9=lengthc(putc(w,'$quote.'));
 put 'B8 ' l1= l2= l3= l4= l5= l6= l7= l8= l9=;
 s=cat('[',put(lead,$quote.),']'); put 'B9 ' s=;
 s=cat('[',putc(w,'$quote.'),']'); put 'B9 ' s=;
 s=cat('[',translate(w,'xy','ab','z','c'),']'); put 'B9 ' s=;
run;

