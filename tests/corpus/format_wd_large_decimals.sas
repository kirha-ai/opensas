/* BUG-wdlargedecimals: a fixed w.d field shows at most 15 significant digits of
   a double (the integer part counts, a leading 0 counts as one) and writes zeros
   beyond them; digits past the 15th are truncated, not rounded. Expected lines
   measured on SAS 9.4 (SAS Studio). Also: the leading 0 before the point goes
   when the field is one column short (0.5 under 3.2 is .50). */
data _null_;
  array v[11] _temporary_ (2.25 0.1 0.3333333333333333 1234.5 1e-7 -2.675
        0.123456789012345678 9.87654321098765432 12345.6789012345678
        123456789.123456789 99.99999999999999);
  do i = 1 to 11;
    x = v[i];
    do d = 12, 15, 17, 20;
      s = putn(x, cats('f', 32, '.', d));
      put i= d= '[' s ']';
    end;
  end;
  x = 2.25;  put x=30.20 x=comma32.20 x=dollar32.18;
  x = 1/3;   put x=32.25 x=z32.20;
  x = 5;     put x=percent32.16;
  x = 1234567890123456.7; put x=32.2;
  x = -0.5;  put x=f6.5 x=f4.3 x=f3.2;
  x = 0.5;   put x=f3.2 x=dollar5.3;
run;
