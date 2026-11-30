/* STAT-HP-001: "Working with Formats" (SAS/STAT 15.4 Chapter 21, physical
 * pp.556-557) in a second HP procedure, and HPREG unformatted noninteger
 * numeric CLASS levels (ORDER=FORMATTED default, Chapter 22 p.561: internal
 * order, BEST-style labels). PROC HPGENSELECT Poisson fits of the getStarted
 * data published in the User's Guide (ch.59 "Getting Started") with a user
 * format in a FORMAT statement merging numeric levels, a format attached in a
 * DATA step, and a character user format; then invented data for HPREG.
 * Expected words: the SAS 9.4 listing of this program (sasrun probe,
 * 2026-11-29), page-break blank lines removed.
 */
options nodate nonumber nocenter linesize=160 pagesize=max; title; footnote;
proc format; value lvl 0='zero' 1-2='pos' other='big'; value $xg 'A','B'='AB' other='rest'; run;
data getStarted;
input C1-C5 Y Total;
datalines;
0 3 1 1 3 2 28.361
2 3 0 3 1 2 39.831
1 3 2 2 2 1 17.133
1 2 0 0 3 2 12.769
0 2 1 0 1 1 29.464
0 2 1 0 2 1 4.152
1 2 1 0 1 0 0.000
0 2 1 1 2 1 20.199
1 2 0 0 1 0 0.000
0 1 1 3 3 2 53.376
2 2 2 2 1 1 31.923
0 3 2 0 3 2 37.987
2 2 2 0 0 1 1.082
0 2 0 2 0 1 6.323
1 3 0 0 0 0 0.000
1 2 1 2 3 2 4.217
0 1 2 3 1 1 26.084
1 1 0 0 1 0 0.000
1 3 2 2 2 0 0.000
2 1 3 1 1 2 52.640
1 3 0 1 2 1 3.257
2 0 2 3 0 5 88.066
2 2 2 1 0 1 15.196
3 1 3 1 0 1 11.955
3 1 3 1 2 3 91.790
3 1 1 2 3 7 232.417
3 1 1 1 0 1 2.124
3 1 0 0 0 2 32.762
3 1 2 3 0 1 25.415
2 2 0 1 2 1 42.753
3 3 2 2 3 1 23.854
2 0 0 2 3 2 49.438
1 0 0 2 3 4 105.449
0 0 2 3 0 6 101.536
0 3 1 0 0 0 0.000
3 0 1 0 1 1 5.937
2 0 0 0 3 2 53.952
1 0 1 0 3 2 23.686
1 1 3 1 1 1 0.287
2 1 3 0 3 7 281.551
1 3 2 1 1 0 0.000
2 1 0 0 1 0 0.000
0 0 1 1 2 3 93.009
0 1 0 1 0 2 25.055
1 2 2 2 3 1 1.691
0 3 2 3 1 1 10.719
3 3 0 3 3 1 19.279
2 0 0 2 1 2 40.802
2 2 3 0 3 3 72.924
0 2 0 3 0 1 10.216
3 0 1 2 2 2 87.773
2 1 2 3 1 0 0.000
3 2 0 3 1 0 0.000
3 0 3 0 0 2 62.016
1 3 2 2 1 3 36.355
2 3 2 0 3 1 23.190
1 0 1 2 1 1 11.784
2 1 2 2 2 5 204.527
3 0 1 1 2 5 115.937
0 1 1 3 2 1 44.028
2 2 1 3 1 4 52.247
1 1 0 0 1 1 17.621
3 3 1 2 1 2 10.706
2 2 0 2 3 3 81.506
0 1 0 0 2 2 81.835
0 1 2 0 1 2 20.647
3 2 2 2 0 1 3.110
2 2 3 0 0 1 13.679
1 2 2 3 2 1 6.486
3 3 2 2 1 2 30.025
0 0 3 1 3 6 202.172
3 2 3 1 2 3 44.221
0 3 0 0 0 1 27.645
3 3 3 0 3 2 22.470
2 3 2 0 2 0 0.000
1 3 0 2 0 1 1.628
1 3 1 0 2 0 0.000
3 2 3 3 0 1 20.684
3 1 0 2 0 4 108.000
0 1 2 2 1 1 4.615
0 2 3 2 2 1 12.461
0 3 2 0 1 3 53.798
2 1 1 2 0 1 36.320
1 0 3 0 0 0 0.000
0 0 3 2 0 1 19.902
0 2 3 1 0 0 0.000
2 2 2 1 3 2 31.815
3 3 3 0 0 0 0.000
2 2 1 3 3 2 17.915
0 2 3 2 3 2 69.315
1 3 1 2 1 0 0.000
3 0 1 1 1 4 94.050
2 1 1 1 3 6 242.266
0 2 0 3 2 1 40.885
2 0 1 1 2 2 74.708
2 2 2 2 3 2 50.734
1 0 2 2 1 3 35.950
1 3 3 1 1 1 2.777
3 1 2 1 3 5 118.065
0 3 2 1 2 0 0.000
;
run;
title 'G1 FORMAT statement numeric merge';
proc hpgenselect data=getStarted; class C1 C2; model Y = C1 C2 / Distribution=Poisson Link=Log; format C1 lvl.; performance nthreads=1; run;
data gs2; set getStarted; length g $1; g=substr('ABCD', mod(_n_,4)+1, 1); format C2 lvl.; run;
title 'G2 attached format and char user format';
proc hpgenselect data=gs2; class C2 g; model Y = C2 g / Distribution=Poisson Link=Log; format g $xg.; performance nthreads=1; run;
data nonint; input x c y; datalines;
1 0.25 3
2 0.5 5
3 0.25 6
4 1.5 9
5 0.5 11
6 1.5 12
7 0.25 15
8 1.5 18
;
run;
title 'R1 HPREG noninteger numeric class';
proc hpreg data=nonint; class c; model y = x c; performance nthreads=1; run;
