/* GAP-fmtdecimalsmore: fit ladders of the percent, euro and parenthesis formats and
   the E format, measured on SAS 9.4 (SAS Studio). NLPCTIw.d drops the grouping before
   it drops decimals; NLPCTNw.d always reserves the minus slot, `%` and a blank;
   EUROw.d writes the sign after the E, tries E with grouping, E without, then
   the plain w.d form (EUROX swaps the point only while all d decimals remain);
   NEGPAREN falls back to COMMAw.d; the E format ignores its d (the mantissa fills
   the width: put(1234.5678,e12.3) is 1.23457E+03); a 3-digit exponent keeps the
   same mantissa width. Values at d = 15..31 included. */
data _null_;
 array v[5] _temporary_ (2.25 -1234.5678 0.000123456 123456.789 .);
 length s $80 f $20 nm $12;
 do k=1 to 8;
  nm=scan('nlpcti nlpctn euro eurox negparen percent comma dollar',k,' ');
  do i=1 to 5;
   x=v[i];
   do d=2,15,16,20,31;
    f=cats(nm,'32.',d);
    s=putn(x,f);
    put 'N ' nm +(-1) '|' i +(-1) '|' d +(-1) '|' s $char40. '|';
   end;
  end;
 end;
run;
data _null_;
 array v[4] _temporary_ (-1234.5678 123456.789 0.5 5);
 length s $80 f $20 nm $12;
 do k=1 to 8;
  nm=scan('nlpcti nlpctn euro eurox negparen percent comma dollar',k,' ');
  do i=1 to 4;
   x=v[i];
   do w=8,10,12,16,20;
   do d=0,2,6,12,15,16;
    if d<w then do;
    f=cats(nm,w,'.',d);
    s=putn(x,f);
    put 'N ' nm +(-1) '|' i +(-1) '|' w +(-1) '|' d +(-1) '|' s $char40. '|';
    end;
   end;
   end;
  end;
 end;
run;
data _null_;
 array v[5] _temporary_ (55555.55 7777777.8 -55555.55 1234.5 -0.5);
 length s $40 f $20;
 do i=1 to 5;
  do w=5,6,7,8,9;
   do d=0,2;
    s=putn(v[i],cats('euro',w,'.',d)); s2=putn(v[i],cats('eurox',w,'.',d)); s3=putn(v[i],cats('negparen',w,'.',d));
    put 'E ' i +(-1) '|' w +(-1) '|' d +(-1) '|' s $char12. '|' s2 $char12. '|' s3 $char12. '|';
   end;
  end;
 end;
run;
data _null_;
 array v[7] _temporary_ (5 -1234.5678 0.000123456 123456789.123 1e-100 1e100 .);
 length s $40 f $20;
 do i=1 to 7;
  do w=7,8,12,20;
   do d=0,2,16;
    if d<w then do; f=cats('e',w,'.',d); s=putn(v[i],f);
    put 'G ' i +(-1) '|' w +(-1) '|' d +(-1) '|' s $char40. '|'; end;
   end;
  end;
  do w=7,8,10,12,16,20,32;
    f=cats('e',w,'.'); s=putn(v[i],f); put 'G ' i +(-1) '|' w +(-1) '|nod|' s;
  end;
 end;
run;
