/* COMMAw.d and DOLLARw.d when the value does not fit (SAS 9.4 runs): the
   grouped form keeps all d decimals or is not used; DOLLAR next tries `$`
   without grouping, still with all d decimals; otherwise the value is
   written as plain w.d (fewer decimals, then E notation). DOLLAR puts `$`
   before the minus sign. Invented values. Expected output: SAS 9.4 listing
   of this program. */
options ls=100 nodate nonumber;
data _null_;
  file print;
  array v[8] _temporary_ (1234.5 12345.678 -1234.5 1234567.25 0.5 -0.25 99999.999 123456789);
  do i = 1 to 8;
    x = v[i];
    put x comma5.1 '|' x comma6.2 '|' x comma7.2 '|' x comma8.2 '|' x comma9.2 '|' x comma10.2 '|' x comma8. '|' x comma6. '|' x comma12.3 '|';
    put x dollar6.2 '|' x dollar7.2 '|' x dollar8.2 '|' x dollar9.2 '|' x dollar10.2 '|' x dollar6. '|' x dollar8. '|';
  end;
run;
