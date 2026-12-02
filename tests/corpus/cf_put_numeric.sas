data _null_;
  length s $10;
  s = put(0.456, percent8.1); put "pct=" s $char8.;
  s = put(1234.5678, 8.2); put "fixed=" s $char8.;
  s = put(-42.567, 8.1); put "neg=" s $char8.;
  s = put(0.5, percent6.); put "pct0=" s $char6.;
  s = put(3, z3.); put "zero3=" s;
run;
