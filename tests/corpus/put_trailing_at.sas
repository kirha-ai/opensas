/* GAP-puttrailingat: a trailing @ (or @@) keeps the output line open for the
   next PUT; the line ends at the next PUT without a hold or at the end of
   the step. It failed loud before. Expected lines are the SAS 9.4 log and
   listing (runs of 2026-12-02); `@` and `@@` behave alike, across
   iterations too. */
data a; n=1; output; n=2; output; run;
data _null_; x=1; y=2;
 put x @; put y;
 put x= @; put y= @; put;
 put 'a' @5 'b' @; put 'c';
 put x @@; put y;
 put x @; put @1 'Z';
 put 'abc' @; put @2 'X';
 put 'abc' @; put / 'def';
 put @10 'x' @; put @3 'y';
 put 'ab' @; put +(-1) 'c';
 put x 3. @; put y;
 put x= @; put 'lit';
 put 'lit' @; put x;
 put x @; put;
 put 'q' @;
run;
data _null_; put 'next'; run;
data _null_; do i=1 to 3; put i @; end; put; do i=1 to 3; put i @@; end; put 'end'; run;
data _null_; set a; put n @; run;
data _null_; set a; put n @@; run;
data _null_; do i=1 to 3; put i @; if i=2 then put; end; run;
data _null_; file print; do i=1 to 2; put i @; end; put 'z'; put 'w' @; run;
data _null_; file print; put 'after'; run;
