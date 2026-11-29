/* STAT-GENMOD-001: ORDER=FREQ with tied CLASS level frequencies.
   SAS 9.4 (SAS/STAT 15.4), 2026-11-29 runs: tied levels start in
   ORDER=FORMATTED order and are then sorted by descending frequency with
   Shell's original gap sequence (n/2, n/4, ..., 1), an unstable sort. The
   rule was fitted on 3- and 5-level probes and predicted all 15 held-out
   cases (4-16 levels, several data orders, a reversing format, a numeric
   CLASS variable) before they were run; the 16-level case is pinned in the
   class_levels.zig unit test (its listing has an unrelated last-digit
   convergence difference). Invented data; expected listing is the SAS
   listing of this program with the page-break blank line before each title
   removed. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote; ods graphics off;
data c2; input g $ @@; x=mod(_n_*7,5)/5; r=mod(_n_*3,4)+1; n=6; datalines;
B A D C B C
;
title 'C2'; proc genmod data=c2 order=freq; class g; model r/n = x g / dist=bin; run;
data c6; input g $ @@; x=mod(_n_*7,5)/5; r=mod(_n_*3,4)+1; n=6; datalines;
F E D C B A F D B
;
title 'C6'; proc genmod data=c6 order=freq; class g; model r/n = x g / dist=bin; run;
data c8; input g $ @@; x=mod(_n_*7,5)/5; r=mod(_n_*3,4)+1; n=6; datalines;
A B C D E F G A C E G
;
title 'C8'; proc genmod data=c8 order=freq; class g; model r/n = x g / dist=bin; run;
data c10; input g $ @@; x=mod(_n_*7,5)/5; r=mod(_n_*3,4)+1; n=6; datalines;
J I H G F E D C B A H G D C
;
title 'C10'; proc genmod data=c10 order=freq; class g; model r/n = x g / dist=bin; run;
proc format; value $rev 'A'='j' 'B'='i' 'C'='h' 'D'='g' 'E'='f' 'F'='e' 'G'='d' 'H'='c' 'I'='b' 'J'='a'; run;
title 'F10'; proc genmod data=c10 order=freq; class g; format g $rev.; model r/n = x g / dist=bin; run;
data n10; set c10; ng = rank(g)-64; run;
title 'N10'; proc genmod data=n10 order=freq; class ng; model r/n = x ng / dist=bin; run;
