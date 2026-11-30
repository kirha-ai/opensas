/* STAT-SASHELP-007 / STAT-CONTENTS-001: the documented Figure B.21 steps
 * (SAS/STAT 15.4 "Coal Seam Thickness Data", PDF p.10923) as written, under
 * SAS 9.4's batch startup options (CENTER, LINESIZE=132; opensas prints no
 * date or page number). Expected output: a SAS 9.4M9 run of these steps
 * preceded by `options linesize=132 pagesize=60 center nodate nonumber;`
 * (the startup values `getoption(...,'startupvalue')` reports), 2026-11-29;
 * the leading page-start blank line is dropped. */
title 'Coal Seam Thickness Data';
proc contents data=sashelp.Thick varnum;
   ods select position;
run;
