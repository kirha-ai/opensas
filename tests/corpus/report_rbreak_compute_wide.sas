/* The text a compute block puts on the summary line is longer than every data
   value: the column is as wide as that text. The assignment is truncated to the
   variable's length (kind is $12, so 'Grand total of all' is stored as
   'Grand total ' and prints as 11 characters) — a report variable from the data
   set keeps its data set length. _BREAK_ is _RBREAK_ on the summary line
   (Procedures Guide, PROC REPORT, p.2106). */
data stock;
  length site $4 kind $12;
  site = 'N1'; kind = 'Bolt'; qty = 4; output;
  site = 'N2'; kind = 'Nut';  qty = 9; output;
  site = 'N3'; kind = 'Pin';  qty = 2; output;
run;

proc report data=stock nowd;
  column site kind qty;
  define site / order;
  define kind / display;
  define qty / analysis sum;
  rbreak after / summarize;
  compute kind;
    if _break_ = '_RBREAK_' then kind = 'Grand total of all';
  endcomp;
run;
