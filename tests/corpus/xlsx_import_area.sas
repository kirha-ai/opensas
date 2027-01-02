/* FEAT-importrange (GH#144): a cell area in the RANGE= statement of
   PROC IMPORT DBMS=XLSX — `range="<sheet>$<start>:<end>"`.

   THE SHAPE that motivates it (D-011: the shape, never the source): a
   published statistical table whose sheet has title rows above the header
   row, imported with `range="Table 1$A4:0"; getnames=yes;` — the area starts
   at the header row and `:0` runs to the last used row and column.

   The workbook (tests/corpus/includes/import_range.xlsx, invented data;
   strings are shared strings, numbers are numeric cells):

     Table 1    A               B     C      D      E    F
        1       Invented table
        2       (no row)
        3       note            code  x
        4       id              name  score  score       amount due
        5       1               Ann   3.5    7      x    10
        6       (no row)
        7       2                     4             y    20.5
        8       3               Bob          9

     S 1 (inline strings): a b / h1 h2 / u v / w z   — the GH#144 sheet
     Wide: A1 t, E1 far / A2 k, B2 v / A3 1, B3 2

   EVERY result below is a SAS 9.4 M9 run (Linux, UTF-8, VALIDVARNAME=V7) of
   this program against the same workbook bytes: the variables, their types
   and lengths, and the values agree; only PROC PRINT's column layout is
   opensas's own. What SAS does:
     - the area's first row gives the names; a blank name cell takes the
       column's letter (E), a repeated name gets _1 (score_1);
     - a row with no cells is an observation of missing values (row 6);
     - types come from the data rows of the area only: column A is numeric
       although A1 and A3 hold text;
     - the last row read is the last one with a cell in the area's columns;
     - an end past the used area keeps the columns asked for (G…Z, empty
       character columns) and stops at the last used row. */
%macro show(ds);
  proc contents data=&ds out=_c(keep=name type length varnum) noprint; run;
  proc sort data=_c; by varnum; run;
  data _null_; file print; put "== &ds"; run;
  proc print data=_c noobs; run;
  proc print data=&ds; run;
%mend;
%macro size(ds);
  data _null_;
    file print;
    dsid = open("&ds"); nvars = attrn(dsid, 'nvars'); nobs = attrn(dsid, 'nlobs'); rc = close(dsid);
    put "&ds: " nvars= nobs=;
  run;
%mend;
%let wb=tests/corpus/includes/import_range.xlsx;

/* the consumer's shape: header on row 4, everything below and right of it */
proc import datafile="&wb" out=a1 dbms=xlsx replace;
    range="Table 1$A4:0";
    getnames=yes;
run;
%show(a1)

/* a start column other than A */
proc import datafile="&wb" out=a2 dbms=xlsx replace; range="Table 1$B4:0"; getnames=yes; run;
%show(a2)

/* an end cell: rows 5-7, columns A-D */
proc import datafile="&wb" out=a3 dbms=xlsx replace; range="Table 1$A4:D7"; getnames=yes; run;
%show(a3)

/* lower case, and the sheet name in single quotes */
proc import datafile="&wb" out=a4 dbms=xlsx replace; range="table 1$a4:d7"; run;
%show(a4)
proc import datafile="&wb" out=a5 dbms=xlsx replace; range="'Table 1'$A4:0"; run;
%show(a5)

/* an end beyond the used area: 26 variables, 4 observations */
proc import datafile="&wb" out=a6 dbms=xlsx replace; range="Table 1$A4:Z99"; run;
%show(a6)

/* the last row with a cell in columns E-F is row 7, with `0` or with F8 */
proc import datafile="&wb" out=a7 dbms=xlsx replace; range="Table 1$E4:0"; run;
%show(a7)
proc import datafile="&wb" out=a8 dbms=xlsx replace; range="Table 1$E4:F8"; run;
%show(a8)

/* the first row of the area has no cells: column letters, data from row 7 */
proc import datafile="&wb" out=a9 dbms=xlsx replace; range="Table 1$A6:0"; run;
%show(a9)

/* text above numbers INSIDE the area: the column is character and a number
   shows as its text (3.5, 7, 10, 20.5) */
proc import datafile="&wb" out=a10 dbms=xlsx replace; range="Table 1$C3:0"; run;
%show(a10)

/* `0` is the last used column of the SHEET (E, from E1), not of the area */
proc import datafile="&wb" out=a11 dbms=xlsx replace; range="Wide$A2:0"; run;
%show(a11)

/* the three GH#144 cases */
proc import datafile="&wb" out=a12 dbms=xlsx replace; range="S 1$A2:0"; getnames=yes; run;
%show(a12)
proc import datafile="&wb" out=a13 dbms=xlsx replace; range="S 1$A2:B3"; getnames=yes; run;
%show(a13)
proc import datafile="&wb" out=a14 dbms=xlsx replace; range="S 1$B1:B3"; getnames=yes; run;
%show(a14)

/* an end with a part left out: no letters = the last used column, no digits
   or 0 = the last used row; a start without letters is column A */
proc import datafile="&wb" out=b1 dbms=xlsx replace; range="Table 1$A4:"; run;
%size(b1)
proc import datafile="&wb" out=b2 dbms=xlsx replace; range="Table 1$A4:B"; run;
%show(b2)
proc import datafile="&wb" out=b3 dbms=xlsx replace; range="Table 1$A4:B0"; run;
%size(b3)
proc import datafile="&wb" out=b4 dbms=xlsx replace; range="Table 1$A4:07"; run;
%size(b4)
proc import datafile="&wb" out=b5 dbms=xlsx replace; range="Table 1$4:0"; run;
%size(b5)
/* row 0 is row 1; an empty sheet name is the first sheet; blanks are allowed
   around the cells */
proc import datafile="&wb" out=b6 dbms=xlsx replace; range="Table 1$A0:0"; run;
%size(b6)
proc import datafile="&wb" out=b7 dbms=xlsx replace; range="$A4:0"; run;
%size(b7)
proc import datafile="&wb" out=b8 dbms=xlsx replace; range="Table 1$ A4 : 0 "; run;
%size(b8)

/* a single cell is a name and no observations: A4 → id, the numeric A5 → _1 */
proc import datafile="&wb" out=c1 dbms=xlsx replace; range="Table 1$A4:A4"; run;
%show(c1)
proc import datafile="&wb" out=c2 dbms=xlsx replace; range="Table 1$A5:A5"; run;
%show(c2)

/* a start below the used rows: the columns, no observations */
proc import datafile="&wb" out=c3 dbms=xlsx replace; range="Table 1$A20:0"; run;
%show(c3)

/* a start right of the used columns, and a reversed area: SAS creates a table
   with no variables and no observations, without an error */
proc import datafile="&wb" out=c4 dbms=xlsx replace; range="Table 1$K4:0"; run;
%size(c4)
proc import datafile="&wb" out=c5 dbms=xlsx replace; range="Table 1$D8:A4"; run;
%size(c5)
/* …but columns K-Z asked for by name exist */
proc import datafile="&wb" out=c6 dbms=xlsx replace; range="Table 1$K4:Z9"; run;
%size(c6)
