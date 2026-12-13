/* BUG-substrpadded: SUBSTR reads (and writes) a character variable at its
   DECLARED length, trailing blanks included. `length c $10; c='ab';` holds
   'ab' + 8 blanks, so positions and lengths up to 10 are valid; only a
   literal or a computed value (trim(c)) is checked against its own width.
   A nonpositive position, or a position/length past the declared width, is
   invalid: NOTE + _ERROR_=1, blank (read) or unchanged target (write). */
data _null_;
  length c $10 d $4 t $6;
  array a[2] $6 a1 a2 ('x' 'y');
  c = 'ab'; d = 'wxyz';
  z1 = substr(c, 1, 3);         put 'Z1 ' z1 $quote12. _error_=; _error_ = 0;
  z2 = substr(c, 5);            put 'Z2 ' z2 $quote12. _error_=; _error_ = 0;
  z3 = substr(c, 11);           put 'Z3 ' z3 $quote12. _error_=; _error_ = 0;
  z4 = substr(c, 1, 11);        put 'Z4 ' z4 $quote12. _error_=; _error_ = 0;
  z5 = substrn(c, 2, 4) || '|'; put 'Z5 ' z5 $quote12. _error_=; _error_ = 0;
  z6 = substr(trim(c), 1, 3);   put 'Z6 ' z6 $quote12. _error_=; _error_ = 0;
  z7 = substr(c, 3, 2) || '|';  put 'Z7 ' z7 $quote12. _error_=; _error_ = 0;
  z8 = substr(a[1], 1, 4) || '|'; put 'Z8 ' z8 $quote12. _error_=; _error_ = 0;
  z9 = substr(c, 0, 2);         put 'Z9 ' z9 $quote12. _error_=; _error_ = 0;
  z10 = substr('hello', -1, 3); put 'Z10 ' z10 $quote12. _error_=; _error_ = 0;
  z11 = substr('hello', 2, 3);  put 'Z11 ' z11 $quote12. _error_=; _error_ = 0;
  substr(c, 5, 2) = 'XY';       put 'L1 ' c $quote12. _error_=; _error_ = 0;
  substr(c, 10, 2) = 'PQ';      put 'L2 ' c $quote12. _error_=; _error_ = 0;
  substr(d, 4, 1) = 'Q';        put 'L3 ' d $quote12. _error_=; _error_ = 0;
  t = 'ab'; substr(t, 7, 1) = 'X';  put 'L4 ' t $quote10. _error_=; _error_ = 0;
  t = 'ab'; substr(t, 0, 1) = 'X';  put 'L5 ' t $quote10. _error_=; _error_ = 0;
  t = 'ab'; substr(t, 2, 0) = 'X';  put 'L6 ' t $quote10. _error_=; _error_ = 0;
  t = 'ab'; substr(t, 2, .) = 'X';  put 'L7 ' t $quote10. _error_=; _error_ = 0;
  t = 'ab'; substr(t, 6, 1) = 'X';  put 'L8 ' t $quote10. _error_=; _error_ = 0;
  t = 'ab'; substr(t, 4) = 'XYZW';  put 'L9 ' t $quote10. _error_=; _error_ = 0;
  t = 'ab'; substr(t, 3, 5) = 'XYZW'; put 'L10 ' t $quote10. _error_=; _error_ = 0;
  x = 'abc'; substr(x, 3, 1) = 'Q'; put 'L11 ' x $quote10. _error_=;
run;
