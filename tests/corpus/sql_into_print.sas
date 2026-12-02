/* BUG-sqlintoprint: SELECT ... INTO does not suppress the query listing;
   only NOPRINT does. SAS 9.4 (2026-12-02) prints the ordinary result for one
   target, several targets, SEPARATED BY, ranges and fewer targets than
   columns, prints nothing under NOPRINT, and prints again after RESET PRINT.
   opensas printed nothing for any INTO query. The column layout below is
   opensas's own PROC SQL listing. */
data s; id=1; grp='a'; v=10.5; output; id=2; grp='b'; v=20; output; id=3; grp='a'; v=.; output; run;
proc sql; select count(*) into :n from s; quit;
proc sql; select id, grp into :i, :g from s; quit;
proc sql; select grp into :l separated by ',' from s; quit;
proc sql; select id, v into :a1-:a3, :b1- from s; quit;
proc sql noprint; select id into :x from s; reset print; select id into :y from s where id>1; quit;
proc sql; select id, grp, v into :p from s where id=2; quit;
data _null_;
  put "n=[&n] i=[&i] g=[&g] l=[&l] a1=[&a1] a3=[&a3] b2=[&b2] x=[&x] y=[&y] p=[&p]";
run;
