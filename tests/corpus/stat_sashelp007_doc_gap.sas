/* STAT-SASHELP-007 loud gap: the documented Figure B.21 steps (SAS/STAT 15.4
 * "Coal Seam Thickness Data", PDF p.10923) select the PROC CONTENTS Position
 * table with ODS SELECT POSITION. That ODS output object is not built yet, so
 * the selection is a visible gap (rc 2), never a silently unfiltered listing.
 * The data itself is covered by stat_sashelp007_data.sas.
 * expect-rc: 2 */
title 'Coal Seam Thickness Data';
proc contents data=sashelp.Thick varnum;
   ods select position;
run;
