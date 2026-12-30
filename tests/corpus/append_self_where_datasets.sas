/* BUG-appendselfcrash (GH#132) — PROC DATASETS APPEND of a member to itself
   under a where= on DATA=. SAS 9.4 run: the same two ERRORs as PROC APPEND
   and 0 observations added; opensas appended 100 rows silently.
   expect-rc: 1 */
data n; do i=1 to 1500; output; end; run;
proc datasets lib=work nolist; append base=n data=n(where=(i>1400)); quit;
