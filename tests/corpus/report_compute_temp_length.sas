/* A character temporary variable in a PROC REPORT compute block takes its
   length from its first assignment in the block text: Procedures Guide, PROC
   REPORT example `compute after manager;` -- the LENGTH statement for TEXT "is
   unnecessary because the longest version appears in the first IF/THEN
   statement". Here t is 2 characters long ('Hi'), so the later 'Hello' is cut
   to 'He'. Position in the text decides, not execution order: the ELSE
   branch runs first for small pts rows. */
data items;
  length grp $2 label $5;
  input grp $ pts;
  label = 'none';
  datalines;
a 10
a 30
a 5
a 40
;
run;

proc report data=items nowd;
  column grp pts label;
  define grp / order;
  define pts / display;
  define label / display;
  compute label;
    if pts > 20 then t = 'Hi'; else t = 'Hello';
    label = t;
  endcomp;
run;
