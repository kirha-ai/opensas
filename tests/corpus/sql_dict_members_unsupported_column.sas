/* GAP-dictmembers: a dictionary.members column opensas cannot source
   truthfully (ENGINE — no per-libref engine record is kept) must fail loud,
   never return a silently blank value.
   expect-rc: 1 */
data work.t1; x=1; run;
proc sql;
  select engine from dictionary.members where libname='WORK';
quit;
