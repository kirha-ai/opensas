/* BUG-datefnshift: a non-integer FILE LINESIZE= is a loud gap. SAS 9.4 M9
   takes `ls=20.5` without a message; the length it then uses is not
   measured. expect-rc: 2 */
data _null_;
  a=123456;
  file log ls=20.5;
  put a a a a;
run;
