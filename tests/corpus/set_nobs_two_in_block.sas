/* GAP-pointnobsmore: two SET statements with NOBS= inside one DO block; each NOBS=
   variable has its own statement's count at compile time, before any read (the block is
   never executed here). Expected values from a real SAS 9.4 run: nx=3 ny=5. */
data x; do i=1 to 3; output; end; run;
data y; do k=10 to 50 by 10; output; end; run;
data _null_; put nx= ny=; if 0 then do; set x nobs=nx; set y nobs=ny; end; stop; run;
