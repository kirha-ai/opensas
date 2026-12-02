/* FEAT-base-stat-graphics: HISTOGRAM general options that shape the ODS
 * graph (Statistical Procedures Table 4.8): GRID, NOBARS, NOHLABEL, NOVLABEL,
 * NOVTICK, VAXISLABEL=, NOCURVELEGEND, ODSTITLE2=, ODSFOOTNOTE= and
 * ODSFOOTNOTE2=. The options listed under "Options for Traditional Graphics
 * Output" (CFILL=, CBARLINE=, FONT=, NOFRAME, ...) are accepted and have no
 * effect on ODS Graphics output (p.423), on HISTOGRAM and on the CDFPLOT,
 * PPPLOT, PROBPLOT and QQPLOT statements; before, each stopped the step.
 * Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data anno; function='label   '; run;
data d; input x @@; datalines;
0.12 0.23 0.31 0.48 0.52 0.76 0.87 1.03 1.29 1.36 1.70 2.28 2.74 3.52 4.85 6.21
;
ods graphics on;
proc univariate data=d noprint;
  var x;
  histogram x / normal(noprint) grid vaxislabel='Share of sample' odstitle2='Second line'
                odsfootnote='First note' odsfootnote2='Second note' nocurvelegend;
  histogram x / nobars nohlabel novlabel novtick normal(noprint);
  histogram x / cfill=ligr cbarline=black cframe=white ctext=blue font='Arial' height=3
                noframe wbarline=2 annotate=work.anno caxis=black lgrid=2 cgrid=gray
                hminor=1 vminor=1 turnvlabels;
  qqplot x / normal cframe=white ctext=blue font=swiss noframe;
  cdfplot x / caxis=black height=2.5;
run;
ods graphics off;
