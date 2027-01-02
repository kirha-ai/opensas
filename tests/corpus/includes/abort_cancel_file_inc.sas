data keepf; x=1; run;
%macro im;
%put in_inc_macro_before;
data keepf other; do i=1 to 4; output; if i=2 then abort cancel file 9; end; run;
%put in_inc_macro_after - must not run;
%mend;
%im
%put inc_after_macro - must not run;
data _null_; put "inc later step - must not run"; run;
