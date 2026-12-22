/* BUG-missingrender: PROC FORMAT VALUE accepts '.', '.A'-'.Z' and '._' keys (SAS 9.4).
   A special missing finds only its own key; '.' matches plain '.'; others fall to OTHER.
   Expected lines measured on SAS 9.4 (SAS Studio). */
proc format; value v .='miss' .A='aa' ._='under' 1='one' other='oth'; run;
data _null_; a=put(.,v.); b=put(.A,v.); c=put(1,v.); d=put(2,v.); e=put(._,v.); f=put(.B,v.); put a= b= c= d= e= f=; run;
proc format; value w .='none' ; run;
data _null_; a=put(.,w.); b=put(.Z,w.); c=put(3,w.); put a= b= c=; run;
