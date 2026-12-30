/* BUG-appendselfcrash (GH#132) — a member appended to itself under a where=
   on DATA=. SAS 9.4 run: "ERROR: Cannot append the file WORK.C to itself."
   "ERROR: File cannot be appended to itself when a WHERE statement is in
   effect." and 0 observations added; opensas appended the filtered rows
   (2700 here) silently. FORCE does not lift it. expect-rc: 1 */
data c; do i=1 to 1500; output; end; run;
proc append base=c data=c(where=(i<=1200)) force; run;
