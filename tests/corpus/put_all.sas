/* `put _character_;` is a SAS 9.4 compile ERROR ("Cannot use _character_ as a
   variable name.", sasrun 2026-11-29, STAT-ARRAYLIST-001): the step stops and
   prints nothing. The `put _all_` / `put (_character_) (=)` listing coverage
   lives in stat_arraylist001_lists.sas.
   expect-rc: 1 */
data _null_;
  length name $ 5 city $ 8;
  name = "Bob";
  city = "Rome";
  age = 42;
  put _all_;
  put _character_;
run;
