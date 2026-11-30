/* STAT-PRINT-001 rule 3: PROC PRINT header stacking before panel splits.
   Invented data; every printed token matches a batched SAS 9.4 run of these
   same steps (linesize=160; spacing is opensas's own). Rules: a listing that
   fits LINESIZE with 1-blank gaps stays on one panel (p11, p12 with Obs at
   159 columns, c1 with split Long/Character/NameA headings); otherwise, when
   some name is wider than its values, every heading, Obs included, is stacked
   one letter per line (p13, c2), and only then does the listing split into
   balanced panels that keep the stacked headings (p90). */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
data p11; array v{11} Abcdefghij01-Abcdefghij11; do r=1 to 2; do i=1 to 11; v{i}=mod(i,10)+r-1; end; output; end; drop i r; run;
proc print data=p11 noobs; run;
data p12; array v{12} Abcdefghij01-Abcdefghij12; do r=1 to 2; do i=1 to 12; v{i}=mod(i,10)+r-1; end; output; end; drop i r; run;
proc print data=p12; run;
data p13; array v{13} Abcdefghij01-Abcdefghij13; do r=1 to 2; do i=1 to 13; v{i}=mod(i,10)+r-1; end; output; end; drop i r; run;
proc print data=p13 noobs; run;
proc print data=p13; run;
data p90; array v{90} Abcdefghij01-Abcdefghij90; do r=1 to 2; do i=1 to 90; v{i}=mod(i,10)+r-1; end; output; end; drop i r; run;
proc print data=p90 noobs; run;
data c1; length LongCharacterNameA $20 LongCharacterNameB $20; array v{10} Abcdefghij01-Abcdefghij10;
 LongCharacterNameA='ab'; LongCharacterNameB='abcde'; do i=1 to 10; v{i}=i; end; drop i; run;
proc print data=c1 noobs; run;
data c2; length LongCharacterNameA $20 LongCharacterNameB $20; array v{13} Abcdefghij01-Abcdefghij13;
 LongCharacterNameA='ab'; LongCharacterNameB='abcde'; do i=1 to 13; v{i}=i; end; drop i; run;
proc print data=c2 noobs; run;
data m2; array v{16} AbcDefGhij01-AbcDefGhij16; do i=1 to 16; v{i}=i*100; end; drop i; run;
proc print data=m2 noobs; run;
