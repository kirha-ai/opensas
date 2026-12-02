/* BUG-bestnarrow: BEST1.-BEST9. in narrow fields. SAS 9.4 M9 writes an
   integer mantissa when fewer than four columns are left for it (123E-13,
   12E-12), chooses fixed or E notation below 1 from the binary exponent
   (BEST6.: 6.27333e-5 is 0.0001, 6e-5 is 6E-5), never writes E notation
   below 1 in fewer than five columns (.01, -.1, 0), and fills the field with
   asterisks when nothing fits. Expected lines are SAS output (runs of
   2026-12-02; 14,292 value/width pairs compared, all equal). */
data _null_;
  array v[12] _temporary_ (1.2345678e-11 -1.2345678e-11 4.5e-7 6.27333e-5 6e-5 0.00095 0.012345678 -0.12345678 1.2345678e10 1.2345678e12 -1234.5678 9.99996);
  do i = 1 to 12;
    x = v[i];
    put '[' x best1. '][' x best2. '][' x best3. '][' x best4. '][' x best5. '][' x best6. '][' x best7. '][' x best8. '][' x best9. ']';
  end;
run;
