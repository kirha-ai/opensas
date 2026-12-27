/* GAP-sqlupdatemore (SAS 9.4 run): a COLUMN named end works inside CASE —
   WHEN/THEN/ELSE position or an operator before it makes it a name, only an
   `end` after an operand closes the CASE. */
data t; input x end; datalines;
1 10
6 20
;
run;
proc sql;
  select case when end > 15 then 'big' else 'small' end as r from t;
  select case when x > 3 then end else 0 end as r from t;
  select case x when 1 then end else end+1 end as r from t;
  select x, case when x > 3 then 1 else end end as r from t where end > 5;
quit;
