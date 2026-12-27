/* BUG-formatglobalstmt (D-014): PROC FORMAT's statement loop ended in a
   private keyword list, so a legal mid-step global killed the step and the
   format was never created ("statement title is not supported", rc 1).
   SAS 9.4M9: &syserr=0, every format below exists, and each global has taken
   effect by the time the next step runs:
     TITLE/TITLE2/FOOTNOTE  stamped on the later PROC PRINT
     OPTIONS OBS=2          the later PROC PRINT reads two rows
     FILENAME               the fileref is usable by a later DATA step
   VALUE, INVALUE and PICTURE each follow a global, so every arm of the loop
   is reached after one. */
data d; x=1; output; x=2; output; x=3; output; run;
proc format;
  title "set inside PROC FORMAT";
  footnote "foot inside PROC FORMAT";
  options obs=2;
  filename fmid temp;
  value myfa 1="a" 2="b" 3="c";
  title2 "second line, between two VALUEs";
  invalue myin "a"=1;
  options nodate;
  picture mypic low-high="009";
run;
%put syserr=&syserr;
proc print data=d; format x myfa.; run;
options obs=max;
title; footnote;
data _null_; file fmid; put "written through fmid"; run;
data _null_; infile fmid; input; put _infile_; run;
data _null_; set d; y=input("a", myin.); put x= myfa. x= mypic. y=; run;
