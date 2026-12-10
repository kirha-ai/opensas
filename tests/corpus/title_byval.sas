/* BUG-byvaltitle: #BYVAL(var)/#BYVAR(var) in a TITLE resolve to the
   FORMATTED value / the label (or name) of the first BY group on the page.
   With BYLINE the BY groups share a page, so the titles print once; a
   FOOTNOTE does not resolve them and prints as written (GAP-printlayout,
   SAS 9.4 listing of this program). */
options nodate nonumber;
data d;
  input g $ x;
  label g = "Treatment Group";
  datalines;
B 3
A 1
A 2
;
run;
proc sort data=d; by g; run;
title "Group: #byval(g)";
title2 "Var: #byvar(g) | first=#byval1";
footnote "End of #byval(g)";
proc print data=d;
  by g;
run;
