/* RBREAK BEFORE and AFTER with IF / ELSE IF / ELSE in a report-item compute
   block, plus a computed numeric column. Report-item blocks run on every row,
   detail and summary, in COLUMN order (Procedures Guide, PROC REPORT, "How PROC
   REPORT Builds a Report" pp.2196-2197); _BREAK_ is _RBREAK_ on a break at the
   beginning or the end of the report and blank on a detail row (p.2106);
   IF-THEN/ELSE is a legal compute statement (p.2100). pts is an
   analysis column, so a bare `pts` is missing inside the blocks: dbl is missing
   on every row and `pts < 20` is true for a missing value (tag = small on every
   detail row; real SAS 9.4 run).
     detail:  tag = small;  dbl = .
     summary: tag = all;    dbl = . */
data scores;
  length grp $8 tag $8;
  grp = 'G1'; tag = 'x'; pts = 10; output;
  grp = 'G1'; tag = 'x'; pts = 5;  output;
  grp = 'G2'; tag = 'x'; pts = 25; output;
run;

proc report data=scores nowd;
  column grp tag pts dbl;
  define grp / order;
  define tag / display;
  define pts / analysis sum;
  define dbl / computed;
  rbreak before / summarize;
  rbreak after / summarize;
  compute dbl;
    dbl = pts * 2;
  endcomp;
  compute tag;
    if _break_ = '_RBREAK_' then tag = 'all';
    else if pts < 20 then tag = 'small';
    else tag = 'big';
  endcomp;
run;
