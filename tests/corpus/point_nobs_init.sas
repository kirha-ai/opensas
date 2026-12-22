/* BUG-pointnobsinit: POINT= starts at 0 and is retained; NOBS= is known at
   compile time (before any read, even when the POINT= read is invalid or the
   SET is never executed). Expected values from a real SAS run. */
data x; do i=1 to 3; output; end; run;
data e; set x; stop; run;
data _null_; put 'T1'; if 0 then set x point=p nobs=n; put p= n=; stop; run;
data _null_; put 'T2'; set x point=p nobs=n; put p= n=; stop; run;
data _null_; put 'T3'; if 0 then set e point=p nobs=n; put p= n=; stop; run;
data _null_; put 'T4'; p=2; set x point=p nobs=n; put p= n= i=; stop; run;
data _null_; put 'T5'; set x(rename=(i=j)); put _n_= p=; if _n_=1 then p=2; set x point=p nobs=n; put _n_= p= n= i=; run;
