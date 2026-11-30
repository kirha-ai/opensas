/* STAT-INPUT-001: `#n` / `/` combinations that stay inside the INPUT buffer
 * (N = the largest #n), real SAS 9.4 values (2026-11-29). H6/H7: a DATALINES
 * record longer than 80 bytes is a card image padded to the next multiple of 80
 * (no flow before column 160); _INFILE_ keeps the true length (85). The width
 * only grows: a short record BEFORE the long one still flows (H10). Invented data. */
data p2; input #1 x #2 y / z; put 'H2 ' x= y= z=;
datalines;
1
2
3
4
5
6
;
data p4; input #2 y #1 x; put 'H4 ' x= y=;
datalines;
1
2
;
data p5; input x / y #2 z; put 'H5 ' x= y= z=;
datalines;
1 2
3 4
;
data c1; input @82 y $5.; l=length(_infile_); put 'H6 ' l= y=;
datalines;
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAXY
next
;
data c2; input @84 y $2. @86 z $2.; put 'H7 ' y=; put 'H7z ' z=;
datalines;
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAXY
nxt
;
data c5; input @82 y $5.; put 'H10 ' y=;
datalines;
next
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAXY
;
