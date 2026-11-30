/* BUG-compareid, corrected by GH#68: PROC COMPARE with an ID statement expects
   both data sets sorted by the ID variables. On this unsorted comparison data
   set SAS 9.4 does NOT report equality: it warns "The data set WORK.COMP is
   not sorted by the ID variables. Observations will be matched using NOTSORTED
   logic" and reports 2 observations in each data set without a match
   (&SYSINFO = 192). opensas used to hash-match the keys and print "No unequal
   values". The NOTSORTED matching is not modeled, so the step fails loud.
   Sorted ID matching is pinned by compare_sysinfo_id.sas. expect-rc: 2 */
data base; input id v; datalines;
1 10
2 20
3 30
;
run;
data comp; input id v; datalines;
3 30
1 10
2 20
;
run;
proc compare base=base compare=comp; id id; run;
