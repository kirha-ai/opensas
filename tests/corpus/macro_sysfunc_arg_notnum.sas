/* BUG-sysfuncifc: a NUMERIC %SYSFUNC argument that does not evaluate to a
   number is an ERROR and the call yields `.` (nothing for a character
   function); later steps still run. SAS 9.4 (2026-12-02) logs for each:
     ERROR: Argument 1 to function ABS referenced by the %SYSFUNC or %QSYSFUNC
            macro function is not a number.
     ERROR: Invalid arguments detected in %SYSCALL, %SYSFUNC, or %QSYSFUNC
            argument list. ...
   and resolves abs(abc) and ifn(1 2,1,2) to `.`, ifc(abc,yes,no) to nothing.
   expect-rc: 1 */
%let a = %sysfunc(abs(abc));
%let b = %sysfunc(ifc(abc,yes,no));
%let c = %sysfunc(ifn(1 2,1,2));
%let d = %sysfunc(sum(1,a+1));
data _null_;
  put "a=[&a] b=[&b] c=[&c] d=[&d]";
run;
