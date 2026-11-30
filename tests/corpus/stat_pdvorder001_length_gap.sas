/* STAT-PDVORDER-001 loud gap: LENGTH DEFAULT=n (valid SAS 9.4: the default
   byte length of new numeric variables; SAS 9.4 run 2026-11-29 of
   `length default=4; x=1; length q $3; y=2;` gives q x y, rc 0). opensas does
   not model DEFAULT=, so the step stops with an ERROR and rc 2 (it used to be
   a misleading "expected ';'" user error, rc 1).
   expect-rc: 2 */
data _null_; file print; put 'BEFORE GAP'; run;
data s9; length default=4; x=1; length q $3; y=2; run;
