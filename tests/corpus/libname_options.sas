/* BUG-libnamedircreate (GH#118b): neither "somedir" nor "otherdir" exists, so
   real SAS 9.4M9 NOTEs both at assignment — independent of ACCESS=READONLY
   and of there being no later step that uses either libref. */
libname src "somedir" access=readonly;
libname out "otherdir";
data _null_;
  put "libname options accepted";
run;
