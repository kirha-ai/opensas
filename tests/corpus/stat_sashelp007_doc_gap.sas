/* STAT-SASHELP-007 loud gap: the documented Figure B.21 steps (SAS/STAT 15.4
 * "Coal Seam Thickness Data", PDF p.10923) select the PROC CONTENTS Position
 * table with ODS SELECT POSITION. The Position table is built (STAT-CONTENTS-001,
 * NOCENTER layout); these steps run under the default OPTIONS CENTER, whose
 * centred layout is not verified, so they stay a visible gap (rc 2), never a
 * silently uncentred listing.
 * The data itself is covered by stat_sashelp007_data.sas.
 * expect-rc: 2 */
title 'Coal Seam Thickness Data';
proc contents data=sashelp.Thick varnum;
   ods select position;
run;
