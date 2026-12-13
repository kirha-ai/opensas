/* BUG-conditionalset: a SET (MERGE, UPDATE, MODIFY) reads only when control
   reaches the statement. A SET under IF reads on the iterations that execute
   it; a SET in a DO loop reads once per DO iteration; a DELETE, RETURN or
   GOTO that leaves the iteration before the statement skips the read. An
   iteration that reads nothing ends the step after its output ("DATA STEP
   stopped due to looping."); a read past the last observation ends it at
   the statement, without output. The variables a SET statement creates
   (IN=, then END=/POINT=/NOBS= in written order) sit ahead of its data
   set's columns in the PDV, which is the PUT _ALL_ order. Invented data. */
data x; do v = 1 to 5; output; end; run;
data y; do w = 10 to 12; output; end; run;
data g; input g v @@; datalines;
1 1 1 2 2 3 2 4 2 5 3 6
;

/* conditional SET: iterations 1-2 read, iteration 3 reads nothing */
data a; if _n_ <= 2 then set x; k = _n_; put 'A ' k= v=; run;
data _null_; if 0 then set a nobs=n; put 'A obs ' n=; stop; run;

/* odd iterations only: iteration 2 reads nothing */
data b; if mod(_n_, 2) = 1 then set x; k = _n_; put 'B ' k= v=; run;

/* the else branch on iteration 1 reads nothing */
data c; if _n_ > 2 then set x; else v2 = _n_; put 'C ' v= v2=; run;

/* SET in an iterative DO: one obs per DO iteration */
data d; do i = 1 to 2; set x end=e; end; put 'D ' _all_; run;
data _null_; if 0 then set d nobs=n; put 'D obs ' n=; stop; run;

/* ... with BY: first./last. at every read */
data e;
  do i = 1 to 2;
    set g; by g;
    f = first.g; l = last.g;
    put 'E ' i= g= v= f= l=;
  end;
run;

/* DOW loop: the statements before it run on the iteration whose SET finds
   end of file */
data f; put 'F pre ' _n_=; do until (eof); set x end=eof; end; run;
data f0; set x; stop; run;
data f2; put 'F2 pre ' _n_=; do until (eof); set f0 end=eof; end; run;

/* two SETs, one conditional: the conditional one's EOF never comes */
data h; set x; if v > 3 then set y; put 'H ' v= w=; run;
/* the conditional one first: its columns come first */
data i; if _n_ = 1 then set y end=ey; set x end=ex; put 'I ' _all_; run;

/* DELETE / RETURN / GOTO before the SET */
data j; k = _n_; if _n_ = 2 then delete; set x; put 'J ' k= v=; run;
data _null_; if 0 then set j nobs=n; put 'J obs ' n=; stop; run;
data l; k = _n_; if _n_ > 3 then return; set x; run;
data _null_; set l; put 'L ' k= v=; run;
data m; k = _n_; if _n_ = 2 then goto skip; set x; skip: m = 1; run;
data _null_; set m; put 'M ' k= v= m=; run;
data n; if _n_ = 2 then delete; merge x y; run;
data _null_; set n; put 'N ' v= w=; run;

/* a never-executed SET: one iteration */
data o; if 0 then set x; k = 1; run;
data _null_; set o; put 'O ' v= k=; run;

/* PDV order of the statement's own variables */
data p; k = 1; set x(in=a) y(in=b) end=e nobs=nn; put 'P ' _all_; run;
data q; merge x(in=a) y(in=b) end=e; if _n_ = 1; put 'Q ' _all_; run;
data r; set y nobs=nn end=last; put 'R ' _all_; run;
