/* STAT-SQL-001 part 2 (slice) — w.d / F / COMMA keep the minus sign of a
   negative value that rounds to zero, and round values one or more ulps away
   from a decimal tie by their exact stored value. Expected output: a real SAS
   9.4 run of this program (2026-11-28). The 17-significant-digit literals are
   exact doubles (round-trip), chosen from a 624-value hex16. probe of SAS.
   NOT pinned here (open gap, see stat-jira.md STAT-SQL-001): values within a
   few ulps BELOW a tie, which SAS often rounds UP (put(2.675, 8.2) is 2.68 in
   SAS 9.4; the double is 2.67499999999999982236...). */
options nodate nonumber nocenter linesize=132 pagesize=max;
title;
data _null_;
  file print;
  input x d;
  a = strip(putn(x, cats('22.', d)));
  b = strip(putn(x, cats('f12.', d)));
  c = strip(putn(x, cats('comma16.', d)));
  length line $80; line = catx(' ', _n_, d, a, b, c);
  put line;
datalines;
-0.4999999999999995 0
0.4999999999999995 0
-0.49999999999999850 0
-0.049999999999999954 1
0.049999999999999954 1
-0.0044999999999999980 2
-0.00044999999999999 3
-2.2499999999999982 1
2.2500000000000018 1
-2.2500000000000018 1
2.6749999999999980 2
-2.6750000000000016 2
1.0004999999999995 3
-1.0005000000000002 3
-0.12344999999999995 4
0.12345000000000002 4
1234.5678904999995 6
-1234.5678905000002 6
;
