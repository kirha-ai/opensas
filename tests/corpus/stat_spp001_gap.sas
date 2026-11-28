/* expect-rc: 2
 * STAT-SPP-001: valid PROC SPP requests owned by later tickets stay loud
 * D-009 gaps and print nothing: here the MODEL statement (STAT-SPP-003).
 * The other gaps (Ripley-Rasson window, COVTEST, distance functions,
 * KERNEL, MARK=, QUADRAT DETAILS, plots) are pinned in
 * src/stat/spp_tests.zig through the captured reporter. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data q; input x y ev c;
datalines;
1 1 1 .
2 3 1 .
7 2 0 5
3 3 0 7
;
proc spp data=q;
 process p = (x, y / area=(0,0,10,10) event=ev);
 trend t = field(x,y,c);
 model p = t;
run;
