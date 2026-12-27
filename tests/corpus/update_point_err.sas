/* expect-rc: 1
   GAP-pointnobsmore: POINT= is not an UPDATE option. SAS 9.4 stops the step (ERROR
   22-322, it reads `point` as a data set name); opensas used to run the step with exit
   code 0. The PUT must not run. */
data x; do i=1 to 3; output; end; run;
data y; do i=1 to 5; k=i*10; output; end; run;
data _null_; put 'must not print'; p=2; update x y point=p; by i; put i= k=; stop; run;
