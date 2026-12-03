/* PROC REPORT DATA= data set options, combined and in the other spellings
   (GH#71). Base SAS Procedures Guide "Data Set Options" (printed p.23);
   Language Reference: Concepts printed p.229: FIRSTOBS=/OBS= count within the
   WHERE-selected subset, for the WHERE= option and the WHERE statement alike.
     where= + obs=1        FAIL rows are B,C,E -> first one: B
     where= + firstobs=2 obs=3   FAIL rows 2..3: C, E
     blank before "("      same as obs=2: A, B
     two-level name        work.items(obs=2): A, B
     option after NOWD     nowd data=items(obs=2): A, B
     obs= + WHERE statement  val>10 selects B..E, first two: B, C
     everything at once    rows 2..4 with val renamed, status dropped, summed by
                           GROUP: x=20+30, y=40
   Invented data. */
data items;
  length grp $4 status $4 site $1;
  input grp $ status $ site $ val;
  datalines;
A PASS x 10
B FAIL x 20
C FAIL x 30
D HOLD y 40
E FAIL y 50
;
run;

title 'where= obs=';
proc report data=items(where=(status = 'FAIL') obs=1) nowd;
  column grp val; define grp / display; define val / display;
run;

title 'where= firstobs= obs=';
proc report data=items(where=(status = 'FAIL') firstobs=2 obs=3) nowd;
  column grp val; define grp / display; define val / display;
run;

title 'blank before the parenthesis';
proc report data=items (obs=2) nowd;
  column grp val; define grp / display; define val / display;
run;

title 'two-level name';
proc report data=work.items(obs=2) nowd;
  column grp val; define grp / display; define val / display;
run;

title 'option after NOWD';
proc report nowd data=items(obs=2);
  column grp val; define grp / display; define val / display;
run;

title 'obs= with a WHERE statement';
proc report data=items(obs=2) nowd;
  where val > 10;
  column grp val; define grp / display; define val / display;
run;

title 'firstobs= obs= rename= drop= with GROUP and RBREAK';
proc report data=items(firstobs=2 obs=4 rename=(val=amount) drop=status) nowd;
  column site amount;
  define site / group;
  define amount / analysis sum 'Total';
  rbreak after / summarize;
run;
