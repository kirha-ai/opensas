/* GAP-emptyoutputmore: PROC EXPORT writes the delimited types TAB and DLM, the
   DELIMITER= statement and the LABEL option (it wrote CSV only). Each file is
   read back raw; the expected records are those of a SAS 9.4M9 run:
   - DBMS=TAB, and a .txt file without DBMS=, are tab-delimited (hex 09);
   - DBMS=DLM is blank-delimited; DELIMITER= replaces the delimiter of any
     delimited type, DBMS=TAB and DBMS=CSV included ('09'x is a tab);
   - a value is quoted when it holds the delimiter or a double quote, with the
     quote doubled: `x,y` is bare under a tab, `"a b"` quoted under a blank;
     a leading blank of a character value is not written (` lead` -> `lead`);
   - a missing numeric is an empty field; an attached format is kept (5.00);
   - LABEL writes the labels (the name when there is none) in double quotes;
   - PUTNAMES=NO drops the header record. */
data a;
  input g $ x y;
  label x='The X';
  format y 8.2;
  datalines;
b 2 5
a 1 4
a . 6
;
data q;
  length s $20;
  s='a b'; t=' lead'; u='x|y'; v="it's"; w='x,y'; z='say "hi"'; n=1.5;
run;
%macro show(tag, file, hex);
data _null_;
  infile "tests/corpus/includes/&file" truncover;
  input;
  %if &hex %then %do; put "&tag>" _infile_ $hex60.; %end;
  %else %do; put "&tag>" _infile_; %end;
run;
%mend;
proc export data=a outfile="tests/corpus/includes/etd_1.txt" dbms=tab replace; run;
%show(TAB, etd_1.txt, 1)
proc export data=a outfile="tests/corpus/includes/etd_2.txt" replace; run;
%show(TXT, etd_2.txt, 1)
proc export data=a outfile="tests/corpus/includes/etd_3.txt" dbms=tab replace label; run;
%show(TABLABEL, etd_3.txt, 1)
proc export data=a outfile="tests/corpus/includes/etd_4.csv" dbms=csv replace label; run;
%show(CSVLABEL, etd_4.csv, 0)
proc export data=a outfile="tests/corpus/includes/etd_5.txt" dbms=dlm replace; run;
%show(DLM, etd_5.txt, 0)
proc export data=a outfile="tests/corpus/includes/etd_6.txt" dbms=dlm replace; delimiter='|'; putnames=no; run;
%show(PIPE, etd_6.txt, 0)
proc export data=a outfile="tests/corpus/includes/etd_7.csv" dbms=csv replace; delimiter=';'; run;
%show(SEMI, etd_7.csv, 0)
proc export data=a outfile="tests/corpus/includes/etd_8.txt" dbms=dlm replace; delimiter='09'x; run;
%show(HEXTAB, etd_8.txt, 1)
proc export data=a outfile="tests/corpus/includes/etd_9.txt" dbms=tab replace; delimiter=','; run;
%show(TABCOMMA, etd_9.txt, 0)
proc export data=q outfile="tests/corpus/includes/etd_10.txt" dbms=dlm replace; run;
%show(QDLM, etd_10.txt, 0)
proc export data=q outfile="tests/corpus/includes/etd_11.txt" dbms=dlm replace; delimiter='|'; run;
%show(QPIPE, etd_11.txt, 0)
proc export data=q outfile="tests/corpus/includes/etd_12.txt" dbms=tab replace; run;
%show(QTAB, etd_12.txt, 1)
