/* FEAT-importrange (GH#144): RANGE= together with GETNAMES=, DATAROW= and
   SHEET= in PROC IMPORT DBMS=XLSX, and the same statements on a whole sheet
   (which the reader used to ignore: GETNAMES=NO and DATAROW= were dropped, so
   the first row silently became the names).

   Workbook: tests/corpus/includes/import_range.xlsx (invented data; its
   layout is drawn in xlsx_import_area.sas). EVERY result is a SAS 9.4 M9 run
   (Linux, UTF-8, VALIDVARNAME=V7) of this program against the same workbook
   bytes; only PROC PRINT's column layout is opensas's own. */
%macro show(ds);
  proc contents data=&ds out=_c(keep=name type length varnum) noprint; run;
  proc sort data=_c; by varnum; run;
  data _null_; file print; put "== &ds"; run;
  proc print data=_c noobs; run;
  proc print data=&ds; run;
%mend;
%let wb=tests/corpus/includes/import_range.xlsx;

/* GETNAMES=NO: the names are the SHEET's column letters and the area's first
   row is data — so every column here is character */
proc import datafile="&wb" out=g1 dbms=xlsx replace; range="Table 1$A4:0"; getnames=no; run;
%show(g1)
proc import datafile="&wb" out=g2 dbms=xlsx replace; range="Table 1$B4:0"; getnames=no; run;
%show(g2)
proc import datafile="&wb" out=g3 dbms=xlsx replace; sheet="S 1"; getnames=no; run;
%show(g3)

/* DATAROW= with a RANGE= is ignored: rows 5-8 with either value */
proc import datafile="&wb" out=d1 dbms=xlsx replace; range="Table 1$A4:0"; getnames=yes; datarow=3; run;
%show(d1)
proc import datafile="&wb" out=d2 dbms=xlsx replace; range="Table 1$A4:0"; getnames=yes; datarow=7; run;
%show(d2)
proc import datafile="&wb" out=d3 dbms=xlsx replace; range="Table 1$A4:0"; getnames=no; datarow=6; run;
%show(d3)

/* DATAROW= on a sheet: the names still come from row 1, the data (and the
   types) from that row on — it may be the names row itself, or past the end */
proc import datafile="&wb" out=d4 dbms=xlsx replace; sheet="Table 1"; getnames=yes; datarow=5; run;
%show(d4)
proc import datafile="&wb" out=d5 dbms=xlsx replace; sheet="Table 1"; getnames=no; datarow=5; run;
%show(d5)
proc import datafile="&wb" out=d6 dbms=xlsx replace; sheet="S 1"; getnames=yes; datarow=1; run;
%show(d6)
proc import datafile="&wb" out=d7 dbms=xlsx replace; sheet="S 1"; getnames=yes; datarow=3; run;
%show(d7)
proc import datafile="&wb" out=d8 dbms=xlsx replace; sheet="S 1"; getnames=yes; datarow=99; run;
%show(d8)

/* SHEET= together with a RANGE= that names a sheet: SHEET= wins and the
   RANGE is ignored — the whole sheet, whichever sheet the range names and
   whichever statement comes first */
proc import datafile="&wb" out=s1 dbms=xlsx replace; sheet="Table 1"; range="Table 1$A4:0"; getnames=yes; run;
%show(s1)
proc import datafile="&wb" out=s2 dbms=xlsx replace; sheet="S 1"; range="Table 1$A4:0"; getnames=yes; run;
%show(s2)
proc import datafile="&wb" out=s3 dbms=xlsx replace; range="Table 1$A4:0"; sheet="S 1"; getnames=yes; run;
%show(s3)
/* …while an area WITHOUT a sheet name is that area of the SHEET= sheet */
proc import datafile="&wb" out=s4 dbms=xlsx replace; sheet="Table 1"; range="A4:0"; getnames=yes; run;
%show(s4)

/* two RANGE statements: the last one is used */
proc import datafile="&wb" out=s5 dbms=xlsx replace; range="Table 1$A4:0"; range="S 1$A2:0"; run;
%show(s5)
