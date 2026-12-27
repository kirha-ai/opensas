/* GAP-pointnobsmore: several `set x point=p;` statements on the same data set and POINT=
   variable in one step each read the observation p names; an invalid read in between
   sets _ERROR_=1 and keeps the values of the last valid read. Expected values from a
   real SAS 9.4 run (the NOTE is the house message for the invalid read,
   NOTE-pointoorhard; SAS writes no message there). */
data x; do i=1 to 3; c=byte(64+i); output; end; run;
data o8;
  p=2; set x point=p; put p= i= _error_=;
  p=9; set x point=p; put p= i= c= _error_=;
  _error_=0;
  p=1; set x point=p; put p= i= _error_=;
  output; stop;
run;
proc print data=o8; run;
