/* BUG-appendselfcrash (GH#132) — a member appended to itself under a WHERE
   statement. SAS 9.4 run: the same two ERRORs as the where= option and 0
   observations added; opensas appended 500 rows silently. expect-rc: 1 */
data h; do i=1 to 1500; output; end; run;
proc append base=h data=h; where i>1000; run;
