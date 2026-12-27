/* GAP-sqlqualmore (SAS 9.4 run): `select zz.* from t` is
   ERROR: Could not expand zz.*, correlation name not found. plus
   ERROR: The following columns were not found in the contributing tables: zz.
   (a user error, rc 1, not an unsupported feature). expect-rc: 1 */
data t; input v; datalines;
1
;
run;
proc sql; select zz.* from t; quit;
