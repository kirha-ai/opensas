/* PROC REPORT listing layout (SAS 9.4 runs, invented data):
   - every column is preceded by its SPACING (DEFINE SPACING=, else the PROC's,
     default 2), the first column too; no blank line under the headers unless
     HEADSKIP; HEADLINE underlines them with dashes;
   - widths: WIDTH=, else the format's width, else 9 for a numeric column
     (BESTw. values) and the variable length for a character one (longer values
     are cut);
   - a header splits at SPLIT= (default /) and wraps to the column width,
     bottom-aligned, left over character and right over numeric columns; a
     blank header has no lines;
   - a spanning header sits above its tallest column, centered (aligned like
     the column over one column), cut to the span, and a text such as -Span- is
     filled with its end character;
   - a LINE without a pointer is centered in the report width, one with @n
     starts at column n; an input without observations prints nothing. */
data d;
  length grp $4 longname $12 code $1;
  input grp $ longname $ code $ val w x;
  format x 6.1;
  label val='Value Label';
  datalines;
a abcdefghijkl X 1 10 1.25
a xy Y 2 20 2.5
b z Z 3 1234567890 3.75
;
run;
proc report data=d nowd; column grp longname code val w x; run;
proc report data=d nowd; column grp val; define grp / display 'A very long header for grp'; define val / 'Another long numeric header'; run;
proc report data=d nowd; column grp longname val w; define longname / width=4; define val / width=3; define w / width=12 format=comma12.; run;
proc report data=d nowd spacing=5; column grp val w; define w / spacing=0; run;
proc report data=d nowd headline headskip; column grp val; run;
proc report data=d nowd headline; column grp val; define grp / spacing=0; run;
proc report data=d nowd headskip split='*'; column grp val; define grp / 'A/B*C'; define val / 'Top/Mid'; run;
proc report data=d nowd; column grp val; define grp / ' '; run;
proc report data=d nowd; column ('-Span-' grp val) ('Two' ('Inner' w) longname); run;
proc report data=d nowd; column ('S' grp) ('T' ('U' val)) ('Wide' w x); run;
proc report data=d nowd; column ('_S_' grp val) ('=E=' w); run;
proc report data=d nowd; column grp val; define grp / group; rbreak after / summarize;
  compute after; line 'Total line'; line @5 'at five' val.sum 6.; line 'x' val.sum 'y'; line val.sum 3.; line @10 'b' @3 'a'; endcomp; run;
proc report data=d nowd; column grp val; where val > 100; run;
