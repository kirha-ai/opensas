/* PROC REPORT: a data set option group on DATA= is accepted, but a
   proc-statement layout option after it (HEADLINE) is still not modelled and
   must fail loud, printing nothing for that step (D-002) — the group must not
   make the header scan lenient (GH#71). The captured diagnostic is pinned by
   the "BREAK/RBREAK and proc options fail loud" test in src/proc.zig.
   Failing step LAST. Invented data.
   expect-rc: 2 */
data items;
  length grp $4;
  input grp $ val;
  datalines;
A 10
B 20
C 30
;
run;

proc report data=items(obs=2) nowd;
  column grp val; define grp / display; define val / display;
run;

proc report data=items(obs=2) nowd headline;
  column grp val; define grp / display; define val / display;
run;
