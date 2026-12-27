/* BUG-sqlupdateskip — UPDATE SET used to skip an unreadable RHS
   (`parseExpr() catch continue`) and drop an unconsumed tail, leaving the
   column unchanged with exit 0. Now refused loudly (D-009). The first step is
   valid and must still update; the second has a dangling operator, the step is
   refused and (BATCH, D-024) later steps are skipped.
   expect-rc: 2 */

data t;
  input x y;
  datalines;
1 2
3 4
;
run;

proc sql;
  update t set y = case when x = 1 then 10 else 20 end, x = x * 2;
  select x, y from t;
quit;

proc sql;
  update t set y = x + 1 x;
quit;

proc sql;
  select x, y from t;
quit;
