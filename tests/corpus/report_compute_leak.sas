data items; input grp $ pts tag $; datalines;
a 10 x
a 30 y
a 5 z
a 40 w
;
proc report data=items nowd;
  column grp pts tag big lastbig;
  define grp / order;
  define pts / display;
  define tag / display;
  define big / computed;
  define lastbig / computed;
  compute big;
    if pts > 20 then big = pts;
  endcomp;
  compute lastbig;
    if pts > 20 then keep = pts;
    lastbig = keep;
    if pts < 20 then tag = 'low';
  endcomp;
run;
