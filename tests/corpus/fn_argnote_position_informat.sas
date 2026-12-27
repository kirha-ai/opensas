/* NOTE-fnargnoteposition: INPUTN names the argument that is wrong.
   An informat that does not load is argument 2 (SAS 9.4 M9: "Argument 2 to
   function INPUTN('12','nosuch') at line 6 column 7 is invalid."); data the
   informat cannot read is argument 1 (fn_argnote_position).
   expect-rc: 1 */
data _null_;
  n = inputn('12', 'nosuch');
  length w $3; w = 'ab'; n = inputn(w, 'nosuch');
run;
