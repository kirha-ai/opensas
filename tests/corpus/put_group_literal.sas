/* BUG-putcolumnsingle: quoted literals inside a PUT group format list are
   written between the values (real SAS: `x=1  ;y=2  ;z=3`). */
data _null_;
  x=1; y=2; z=3;
  put (x y z) (= :3. ' ;');
  put (x y z) (3. '|');
run;
