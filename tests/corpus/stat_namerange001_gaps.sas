/* expect-rc: 2
 * STAT-NAMERANGE-001: a name range list in a context opensas does not resolve
 * yet (here the KEEP= data set option, which used to keep only the two
 * endpoints; PROC PRINT VAR, the earlier example, is now resolved) fails
 * visibly (D-009 gap) and ends the run. Arithmetic `x--y` (x minus minus y)
 * is unaffected. The other unresolved contexts (DROP= options, plain PUT,
 * RETAIN, FORMAT, LENGTH, PROC BY/CLASS/TABLES) are covered by the
 * parser.zig unit test "STAT-NAMERANGE-001". Invented data.
 */
data one; x=1; a=5; c='k'; y=2; z=9; run;
data _null_; file print; set one; d=x--y; numeric=1; e=x-numeric-y; put 'G00 ' d= e=; run;
data k1; set one(keep=a--y); run;
