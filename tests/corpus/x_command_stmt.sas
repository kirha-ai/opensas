/* D-022 (BUG-xstmtsilentnoop): X is still inert — `somedir/sub` is NOT created —
   but the mid-step X below now emits `NOTE: X statement not executed …` on
   stderr. This golden is stdout-only, so it is unchanged; the NOTE text is
   pinned by the captured-reporter test in src/parser.zig and the rc-0 /
   step-continues half by x_dm_note.sas.
   BUG-libnamedircreate (GH#118b): `somedir` itself does not exist either, so
   the libname statement now also NOTEs that — real SAS 9.4M9 gives this NOTE
   at every LIBNAME whose directory is missing, independent of later use. */
libname mylib "somedir";
data _null_;
  x mkdir "somedir/sub";
  msg = "step still runs";
  put msg;
run;
