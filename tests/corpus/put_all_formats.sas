/* PUT _ALL_ and a (_ALL_)(=) / (_NUMERIC_)(=) group list write each
 * variable's stored format (y=10.00, d=04OCT2014), as named output does.
 * CALL SLEEP is accepted (default unit 0.001 s) and changes no variable.
 * Invented data.
 */
data a;
  input g $ x y d;
  format y 6.2 d date9.;
  datalines;
a 1.5 10 20000
;
data _null_;
  set a;
  put (_all_)(=);
  put _all_;
  put (_numeric_)(=);
  put (_all_)(=) / 'next';
  call sleep(1);
  call sleep(1, 0.001);
  put 'slept';
run;
