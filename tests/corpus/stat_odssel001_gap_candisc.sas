/* STAT-ODSSEL-001 loud gap: PROC CANDISC tests each table against an ODS
   EXCLUDE list itself (SAS-verified fixtures), but its ODS SELECT listing is
   not verified; it used to print nothing at rc 0. Invented data.
   expect-rc: 2 (D-009 gap) */
data g; input grp $ x y; datalines;
A 1.0 2.1
A 1.4 2.6
A 0.8 1.9
B 2.9 3.8
B 3.3 4.4
B 2.5 3.6
C 1.9 5.2
C 2.4 5.9
C 2.0 6.1
;
ods select CanCorr;
proc candisc data=g; class grp; var x y; run;
