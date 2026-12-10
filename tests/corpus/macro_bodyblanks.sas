/* GAP-macromisc — the blanks of a macro body as SAS writes them where the
   call lands in text (a "..." string, a %LET value): blanks before a macro
   statement, %MEND, %END or a %THEN branch's ';' drop; leading blanks drop
   until the call has produced something; block comments drop; a line end
   is one blank. Resolved values keep their blanks. */
%macro b1; MCALL %mend;
%macro b2; A %let q=1;   B%mend;
%macro b3; A%let q=2;B %mend;
%macro b4; %do i=1 %to 3; x&i %end; %mend;
%macro b5; A %if 1 %then %do;  B  %end;  %else %do; Z %end;  C  %mend;
%macro b6;[%if 0 %then  B  ; %else   E   ;]%mend;
%macro b7; A /* note */ B %mend;
%macro b8; a
b
  c
%mend;
%macro b9; A %b1 B %mend;
%macro b10(p); x &p %mend;
%macro b11; "a  %let q=1;  b" %mend;
%let pad=%str(x  );
%macro b12; &pad  %let q=1;%mend;
%let v9=[%b9];
data _null_;
  length s $40;
  s = "[%b1]";  put s;
  s = "[%b2]";  put s;
  s = "[%b3]";  put s;
  s = "[%b4]";  put s;
  s = "[%b5]";  put s;
  s = "%b6";    put s;
  s = "[%b7]";  put s;
  s = "[%b8]";  put s;
  s = "&v9";    put s;
  s = "[%b10()]"; put s;
  s = "[%b10(q)]"; put s;
  s = "[%b12]"; put s;
run;
%let v11=[%b11];
data _null_;
  length s $40;
  s = symget('v11'); put s;
run;
/* In program text a macro statement still separates two tokens. */
%macro pq; data _null_; y = 1 %if 1 %then %do;+5%end;; put y=; run; %mend;
%pq
