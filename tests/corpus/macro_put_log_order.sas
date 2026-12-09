/* GAP-sysfuncmore: the log keeps the order of events. %PUT lines, among them
   one whose own resolution raised an ERROR, and the diagnostics of the steps
   between them. SAS 9.4 writes the ERROR, then the line with the failed %EVAL
   resolved to nothing.
   expect-rc: 1 */
%put first;
data _null_;
  y = z;
run;
%put A=[%eval(3.5)];
%put second;
%put &nosuch;
%put third;
