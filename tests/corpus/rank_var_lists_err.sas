/* GAP-rankvarlists — the errors a VAR variable list can raise in PROC RANK.
   SAS 9.4 runs: a character variable brought in by `_all_`, `_character_`,
   `c:`, `a--b` or `a-character-b` is "ERROR: Variable c in list does not
   match type prescribed for this list."; RANKS is counted against the
   expanded list; a reversed name range is "Starting variable after ending
   variable in data set."; an unknown range endpoint or plain name is
   "Variable NOPE not found." (reported before the no-match WARNING of a
   prefix in the same list); a VAR list emptied by no-match lists with a
   RANKS statement is "RANKS statement given but the VAR statement was
   missing.". Each stops the step. NOSYNTAXCHECK lets every step run.
   expect-rc: 1 */
options nosyntaxcheck;
data a; input g x1 c $ x2 y z1 gg; datalines;
1 3 a 40 7 2 1
1 1 b 10 5 9 1
2 2 c 30 6 4 2
2 5 d 20 8 1 2
;
run;
proc rank data=a out=o1; var _all_; run;
proc rank data=a out=o2; var _character_; run;
proc rank data=a out=o3; var c:; run;
proc rank data=a out=o4; var x1--y; run;
proc rank data=a out=o5; var x1-character-y; run;
proc rank data=a out=o6; var x:; ranks r1; run;
proc rank data=a out=o7; var y--x1; run;
proc rank data=a out=o8; var x1--nope; run;
proc rank data=a out=o9; var x: nope q:; run;
proc rank data=a out=o10; var x1-x3; run;
proc rank data=a out=o11; var q:; ranks r1; run;
data n; set a(drop=c); run;
proc rank data=n out=o12; var _character_; run;
proc rank data=a out=o13; var _char_; run;
