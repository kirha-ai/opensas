/* GAP-comparemore: WHERE ALSO and WHERE SAME [AND] augment the WHERE statement
   in effect, as (old) and (new); with none in effect the new expression stands
   alone, and a later plain WHERE replaces the whole clause. Every R line and
   &SYSINFO value is what SAS 9.4 gives for this program. Invented data. */
data a; do x=1 to 10; y=mod(x,3); output; end; run;
%macro t(tag, stmts);
proc sort data=a out=o; &stmts by x; run;
data _null_; set o; put "R &tag " x=; run;
data d; set a; &stmts run;
data _null_; set d; put "D &tag " x=; run;
%mend;
%t(also,     %str(where x>2; where also x<6;))
%t(alone,    %str(where also x<4;))
%t(twice,    %str(where x>2; where also x<8; where also y=1;))
%t(replaced, %str(where x>2; where also x<6; where x>8;))
%t(sameand,  %str(where x>2; where same and x<6;))
%t(same,     %str(where x>8; where same x<10;))
%t(parens,   %str(where x=1 or x=9; where also y=0;))
%t(cleared,  %str(where x>2; where; where also x<4;))
%t(sameonly, %str(where same and x<4;))
%t(ops,      %str(where x between 3 and 9; where also y in (0,1) and x ne 4;))
data b; do x=1 to 5; y=x; output; end; run;
data c; set b; if x=4 then y=0; run;
proc compare base=b compare=c noprint; where x>1; where also x<4; run;
%let narrow=&sysinfo;
proc compare base=b compare=c noprint; where x>1; where also x<5; run;
%let wide=&sysinfo;
data _null_; put "S &narrow &wide"; run;
