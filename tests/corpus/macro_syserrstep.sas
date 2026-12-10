/* BUG-sysccsteperr — &SYSERR is the code of the step that just ended: 0
   clean (a NOTE about invalid data counts nothing), 4 after a WARNING, 1012
   after a failed DATA step or PROC SQL, 3000 after another failed PROC.
   &SYSCC keeps the highest code seen until %LET SYSCC= resets it; an invalid
   open-code statement raises it to 3000, an unknown option to 1012. &SYSERR
   is read-only. NOSYNTAXCHECK lets the steps after a failure run.
   expect-rc: 1 */
options nosyntaxcheck;
data a; x=1; run;
%let r1=&syserr/&syscc;
data b; x=input('abc', 8.); run;
%let r2=&syserr/&syscc;
data c; x=1; drop zz; run;
%let r3=&syserr/&syscc;
data d; set nosuch; run;
%let r4=&syserr/&syscc;
data e; x=1; run;
%let r5=&syserr/&syscc;
proc print data=nosuch; run;
%let r6=&syserr/&syscc;
proc sql; select zz from a; quit;
%let r7=&syserr/&syscc;
%let syscc=0;
proc means data=a; var zz; run;
%let r8=&syserr/&syscc;
%let syscc=0;
foo bar;
data _null_; run;
%let r9=&syscc;
%let syscc=0;
options nosuchopt;
data _null_; run;
%let r10=&syscc;
%let syscc=3;
data c; x=1; drop zz; run;
%let r11=&syserr/&syscc;
%let syscc=5000;
data d; set nosuch; run;
%let r12=&syserr/&syscc;
%let syserr=7;
%let r13=&syserr;
%let r14=&syserrortext;
data _null_;
  put "&r1 &r2 &r3 &r4 &r5 &r6 &r7 &r8 &r9 &r10 &r11 &r12 &r13";
  put "&r14";
run;
