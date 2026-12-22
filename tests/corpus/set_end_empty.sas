/* GAP-pointnobsmore: an END= variable is 1 before the first read when its statement has
   no observation to read: an empty data set, a WHERE= or OBS=0 that leaves nothing, a
   concatenation, MERGE or UPDATE whose inputs are all empty, a second or nested SET.
   With one non-empty input it starts at 0. Expected values from a real SAS 9.4 run. */
data x; do i=1 to 3; output; end; run;
data y; do i=1 to 2; k=i; output; end; run;
data e; set x; stop; run;
data e2; set y; stop; run;
data _null_; put 'E1 where none'; if _n_=1 then put last=; set x(where=(i>5)) end=last; put 'never'; run;
data _null_; put 'E2 merge both empty'; if _n_=1 then put last=; merge e e2 end=last; by i; put 'never'; run;
data _null_; put 'E3 merge one empty'; if _n_=1 then put last=; merge e y end=last; by i; put _n_= last=; run;
data _null_; put 'E4 concat both empty'; if _n_=1 then put last=; set e e2 end=last; put 'never'; run;
data _null_; put 'E5 concat first empty'; if _n_=1 then put last=; set e y end=last; put _n_= last=; run;
data _null_; put 'E6 second set empty'; put _n_= l2=; set x; set e end=l2; put 'never'; run;
data _null_; put 'E7 second set empty first'; put _n_= l1= l2=; set e end=l1; set x end=l2; put 'never'; run;
data _null_; put 'E8 obs=0'; if _n_=1 then put last=; set x(obs=0) end=last; put 'never'; run;
data _null_; put 'E9 idiom'; if last then put 'empty input'; set e end=last nobs=n; run;
data _null_; put 'E10 update empty'; if _n_=1 then put last=; update e e2 end=last; by i; put 'never'; run;
data _null_; put 'E11 nested'; put _n_= l=; if _n_ < 5 then set e end=l; put 'after' l=; if _n_>2 then stop; run;
data _null_; put 'E12 set by empty'; if _n_=1 then put last=; set e end=last; by i; put 'never'; run;
