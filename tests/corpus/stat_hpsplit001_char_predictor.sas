/* expect-rc: 1
 * STAT-HPSPLIT-001: "Specifying a character variable in a MODEL statement
 * without previously declaring it in a CLASS statement results in an error"
 * (Chapter 68, MODEL Statement). SAS 9.4 logs "Character variable appeared
 * on the MODEL statement without appearing on a CLASS statement." and
 * "Unable to create a usable predictor variable set." Invented data.
 */
data d;
input y x1 c $;
datalines;
1 1 a
2 2 b
3 3 a
;
run;
proc hpsplit data=d;
model y = x1 c;
run;
