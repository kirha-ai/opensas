/* BUG-wdlargedecimals: a nested label may be a bare w.d (SAS 9.4 accepts [8.2]);
   expected lines measured on SAS 9.4 (SAS Studio). */
proc format;
 value v 1=[8.2] 2=[best6.] 3=[comma8.1];
run;
data _null_;
 x=1; y=put(1234.567,v.); z=put(x,v.); put y= z=;
 w=put(2,v.); put w=;
run;
