/* GAP-pointnobsmore: a fractional POINT= value is truncated and a value between 0 and 1
   reads observation 1; zero, a negative value and a truncated value past the end are
   invalid reads (_ERROR_=1, the variables keep their values). Expected values from a
   real SAS 9.4 run (the NOTE is the house message for an invalid read,
   NOTE-pointoorhard; SAS writes no message there). */
data x; do i=1 to 3; output; end; run;
data _null_;
  do p=0.5, 3.999, 2.5, 0.0001, -0.5, -0.0001, 4.2, 1e-20, 3.0000001, 1.9999999;
    i=.; _error_=0; set x point=p; put p= i= _error_=;
  end;
  _error_=0; stop;
run;
