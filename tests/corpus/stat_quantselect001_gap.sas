/* expect-rc: 2
 * STAT-QUANTSELECT-001: valid PROC QUANTSELECT features owned by later
 * tickets (here the PARTITION statement, STAT-QUANTSELECT-008) fail visibly
 * as a D-009 gap without printing a partial listing. Invented data.
 */
data q; input x y; datalines;
1 1.2
2 1.9
3 3.4
4 3.8
5 5.3
;
proc quantselect data=q seed=1;
partition fraction(validate=0.4);
model y = x;
run;
