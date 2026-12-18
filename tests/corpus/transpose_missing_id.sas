/* expect-rc: 1
   SAS Studio: a missing ID skips a value, while BY and COPY retain the row.
   Missing components also skip a compound ID. Zero is a valid ID. */
data have;
  input g $ k t $ val seq;
  datalines;
A 0 X 10 1
A . X 90 2
A 2 . 80 3
A 3 Y 20 4
B . . 70 5
;
run;
proc transpose data=have out=pair prefix=v delimiter=_;
  by g; id k t; var val;
run;
data _null_; set pair; put 'PAIR ' (_all_)(=); run;
proc transpose data=have out=copied prefix=v;
  by g; id k; var val; copy seq;
run;
data _null_; set copied; put 'COPY ' (_all_)(=); run;

/* Repeated missing IDs do not collide, even with no valid ID at all. */
proc transpose data=have out=empty;
  where missing(k); id k; var val;
run;
data _null_; set empty; put 'EMPTY ' (_all_)(=); run;

proc transpose data=have out=none;
  where missing(k); by g; id k t; var val;
run;
data _null_; set none; put 'NONE ' (_all_)(=); run;
