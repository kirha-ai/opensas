/* expect-rc: 2
   BUG-formatglobalstmt / BUG-globalstmtloops, the other half of D-014: the
   three loops skip (FORMAT, EXPORT) or run (SQL) ONLY the legal mid-step
   globals. A statement that is not one still fails loud, in every loop, even
   right after a global that was accepted. NOSYNTAXCHECK keeps the later steps
   running so one fixture shows all three. The SELECT after the bad SQL
   statement still runs (PROC SQL goes on to its next statement) and carries
   the TITLE the failed FORMAT step had already set. */
options nosyntaxcheck;
data d; x=1; run;
proc format;
  title "t";
  titlex "not a statement";
  value neverfa 1="a";
run;
proc export data=d outfile="tests/corpus/includes/gsl_neg.csv" dbms=csv replace;
  options nodate;
  optionz nodate;
run;
proc sql;
  options nodate;
  optionz nodate;
  select x from d;
quit;
