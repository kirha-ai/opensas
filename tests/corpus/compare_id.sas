/* BUG-compareid, corrected by GH#68 and GAP-comparemore: PROC COMPARE with
   an ID statement on an unsorted comparison data set. SAS 9.4 does NOT report
   equality: it merges by ID until it reads an observation out of order, warns
   "The data set WORK.COMP is not sorted by the ID variables. Observations
   will be matched using NOTSORTED logic" and pairs the rest one to one. Here
   that leaves 2 observations in each data set without a match (&SYSINFO =
   192). opensas used to hash-match the keys and print "No unequal values".
   Sorted ID matching is pinned by compare_sysinfo_id.sas, more unsorted
   shapes by compare_id_unsorted.sas. */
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
proc compare base=base compare=comp out=diff outall noprint; id id; run;
%let s=&sysinfo;
data _null_; put "S &s"; run;
data _null_; set diff; put "R " _type_ _obs_ id= v=; run;
