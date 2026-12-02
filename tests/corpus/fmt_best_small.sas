/* BUG-best8small: BESTw. keeps fixed notation for values down to 1e-5 instead
   of switching to E notation as soon as that shows more digits. Below 1e-5,
   or when the first significant digit falls beyond the field, it uses E
   notation. Every line of the expected output is real SAS 9.4 M9 output. */
data _null_;
  do x = 0.000627333, 0.0000627333, 0.00000627333, 0.000999996, 0.0001234567,
         0.00009876543, 0.000012345, 1.2345e-7, 0.0000001, 0.00001, 0.05,
         -0.0000999996, -0.00000999996, -0.000627333;
    put x best8. '|' x best12. '|' x best9. '|' x best16. '|' x best10. '|';
  end;
  y = 0.0000001; put y=;
run;
