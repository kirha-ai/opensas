/* BUG-exportnoreplace: PROC EXPORT without REPLACE must not overwrite an
   existing output file (it did, silently — data loss). SAS 9.4M9 run: "NOTE:
   Export cancelled.  Output file <path> already exists. Specify REPLACE option
   to overwrite it.", the step stops with errors (&SYSERR 1012) and the file
   keeps its content. Here the line is the step's ERROR. NOSYNTAXCHECK lets
   the last step run to show the file still holds x=1.
   expect-rc: 1 */
options nosyntaxcheck;
data a; x=1; run;
proc export data=a outfile="tests/corpus/includes/enr_keep.csv" dbms=csv replace; run;
data a; x=2; run;
proc export data=a outfile="tests/corpus/includes/enr_keep.csv" dbms=csv; run;
data _null_;
  infile "tests/corpus/includes/enr_keep.csv";
  input;
  put 'FILE>' _infile_;
run;
