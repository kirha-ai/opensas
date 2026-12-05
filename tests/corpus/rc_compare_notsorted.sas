/* GAP-comparemore: PROC COMPARE BY … NOTSORTED pairs the BY groups of the two
   data sets in order; the first pair that differs ends the step in ERROR, OUT=
   is not replaced and &SYSINFO adds 32768 to the bits established up to there
   (data set label, variable attributes, variable-only bits, values compared
   unequal, extra observations of finished groups). ID … NOTSORTED mismatches
   report the same bits. Every S / R line is what SAS 9.4 writes for this
   program. NOSYNTAXCHECK keeps the later steps running; the errors still make
   the run exit 1. expect-rc: 1 */
options nosyntaxcheck;
%macro cmp(tag, b, c, by=by x notsorted);
data bb; do x=&b; y=x*10; output; end; run;
data cc; do x=&c; y=x*10; output; end; run;
data keep; k=1; run;
proc compare base=bb compare=cc out=keep outall noprint; &by; run;
%let s=&sysinfo;
data _null_; put "S &tag &s"; run;
data _null_; set keep; put "R &tag " _all_; run;
%mend;
%cmp(equal,   %str(3,1,3), %str(3,1,3))
%cmp(trail,   %str(3,1),   %str(3,1,3))
%cmp(short,   %str(3,1,3), %str(3,1))
%cmp(extra,   %str(3,3,1), %str(3,1,1))
%cmp(ignored, %str(3,1,2), %str(3,1,2), by=by descending x notsorted)
%cmp(order,   %str(3,1,2), %str(3,2,1))
%cmp(late,    %str(3,1,3), %str(3,1,2))
data bb(label='L1'); input g $ h x y; label y='aaa'; datalines;
a 1 1 10
a 1 2 10
b 1 3 10
;
data cc; input g $ h x y z; datalines;
a 1 1 10 1
a 1 2 10 1
a 1 3 10 1
b 2 3 10 1
;
data dd; set cc; y=11; if _n_=3 then delete; run;
%macro s(tag, b, c, stmts);
proc compare base=&b compare=&c noprint; &stmts run;
%let s_&tag=&sysinfo;
%mend;
%global s_by s_swapped s_var s_values s_id s_idx s_nobase s_nocomp;
%s(by,      bb, cc, by g h notsorted;)
%s(swapped, cc, bb, by g h notsorted;)
%s(var,     bb, cc, by g h notsorted; var x;)
%s(values,  bb, dd, by g h notsorted;)
%s(id,      bb, dd, id g h notsorted;)
%s(idx,     bb, cc, id g h x notsorted;)
data none; set bb; stop; run;
%s(nobase,  none, bb, by g notsorted;)
%s(nocomp,  bb, none, by g notsorted;)
data c3; length g $3; g='ab'; y=1; run;
data c8; length g $8; g='ab'; y=2; run;
%global s_len;
%s(len,     c3, c8, by g notsorted;)
data _null_;
  put "S by &s_by swapped &s_swapped var &s_var values &s_values";
  put "S id &s_id idx &s_idx nobase &s_nobase nocomp &s_nocomp len &s_len";
run;
