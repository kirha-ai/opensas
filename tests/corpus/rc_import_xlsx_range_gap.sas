/* FEAT-importrange (GH#144): what stays a LOUD NAMED GAP (exit 2) — SAS 9.4
   M9 imports all four, opensas does not, and it says which:
     1. a named range the workbook defines (`myname` = 'Table 1'!$A$4:$D$7;
        SAS reads id name score score_1, 3 obs);
     2. an area whose end is not a plain cell — SAS reads "A4:B3x" as A4:B3;
     3. a numeric cell that is not a whole number as a column name — SAS
        names 3.5 `_3D5`;
     4. a numeric cell in a character column whose stored text SAS would
        re-render (0.30000000000000004, 1.0E-3 in sheet Num, column m).
   Nothing is imported in any of them: stdout stays empty.
   expect-rc: 2 */
%let wb=tests/corpus/includes/import_range.xlsx;
proc import datafile="&wb" out=a dbms=xlsx replace; range="myname"; run;
proc import datafile="&wb" out=b dbms=xlsx replace; range="Table 1$A4:B3x"; run;
proc import datafile="&wb" out=c dbms=xlsx replace; range="Table 1$A5:0"; run;
proc import datafile="&wb" out=d dbms=xlsx replace; sheet="Num"; run;
data _null_;
  file print;
  n = exist('a') + exist('b') + exist('c') + exist('d');
  put "imported: " n;
run;
